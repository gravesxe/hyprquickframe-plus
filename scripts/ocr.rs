// Copyright (c) 2026 Ronin-CK
//
// This source code is licensed under the MIT license found in the
// LICENSE file in the root directory of this source tree.

//! OCR a screenshot with a local or remote vision model and print the text.
//!
//! Usage: hqf-ocr IMAGE
//!
//! Config comes from env vars (shell.qml fills them from config.toml [ocr]):
//!   HQF_OCR_PROVIDER  "ollama" (default) or "openai" (any OpenAI-compatible
//!                     server: llama.cpp, LM Studio, vLLM, OpenRouter, OpenAI...)
//!   HQF_OCR_ENDPOINT  default http://localhost:11434 (ollama) /
//!                     http://localhost:8080/v1 (openai)
//!   HQF_OCR_MODEL     default deepseek-ocr:3b
//!   HQF_OCR_PROMPT    "auto" (default) picks the right prompt for the model
//!   HQF_OCR_API_KEY_ENV  name of the env var holding an API key (openai only)
//!   HQF_OCR_TIMEOUT   seconds, default 120 (per network operation)
//!
//! http_proxy / https_proxy / no_proxy are honoured.
//! Prints the text on stdout. Exit 1 + message on stderr on failure.

use std::env;
use std::fs;
use std::io::{self, Read, Write};
use std::path::Path;
use std::process::ExitCode;
use std::sync::LazyLock;
use std::time::Duration;

use base64::Engine;
use regex::{Captures, Regex};
use serde_json::{Value, json};

// Vision LLMs follow instructions, so tell them exactly what "good OCR" means.
const GENERAL_PROMPT: &str = r#"Transcribe all text in this image. Output ONLY the transcribed text: no preamble, no explanation, no description of the image.

Rules:
- Keep the original reading order, line breaks, paragraphs, lists and indentation.
- Text in a monospaced font (source code, terminal output, shell sessions, config files, logs) goes in a fenced code block. Add a language tag when it is clear (python, bash, json, ...; use console for a terminal session that shows prompts). Copy whitespace, indentation and symbols exactly.
- Mathematics (formulas, equations, Greek letters, math-font symbols, sub/superscripts) is written as LaTeX: inline $...$ and display $$...$$, using proper commands such as \frac, \sum, \int, \sqrt, \mathbb{R}, \mathbf, \mathcal.
- Tables become Markdown tables.
- Use Markdown headings, bold and italics only where the text is clearly styled that way.
- Do not translate, fix spelling, summarise or add anything. Write [illegible] for unreadable parts.
- If there is no text in the image, output nothing."#;

// DeepSeek-OCR is trained on fixed task prompts and ignores free-form
// instructions (and is sensitive to exact punctuation). Its markdown mode
// already emits LaTeX for maths and fenced blocks for code.
const OCR_MODEL_PROMPTS: &[(&str, &str)] = &[("deepseek-ocr", "Convert the document to markdown.")];

const DEFAULT_TIMEOUT: f64 = 120.0;
// Cap on how much of a reply we read, so a broken server cannot eat memory.
const MAX_REPLY: u64 = 64 * 1024 * 1024;

fn default_endpoint(provider: &str) -> Option<&'static str> {
    match provider {
        "ollama" => Some("http://localhost:11434"),
        "openai" => Some("http://localhost:8080/v1"),
        _ => None,
    }
}

/// Whitespace as Python's str.isspace() sees it: Unicode White_Space plus
/// the ASCII separators U+001C..U+001F. Used so trimming matches the old tool.
fn is_space(c: char) -> bool {
    c.is_whitespace() || ('\u{1c}'..='\u{1f}').contains(&c)
}

fn strip(s: &str) -> &str {
    s.trim_matches(is_space)
}

/// Env var, trimmed; empty or unset (or not UTF-8) gives the default.
fn env_or(name: &str, default: &str) -> String {
    match env::var(name) {
        Ok(v) if !strip(&v).is_empty() => strip(&v).to_string(),
        _ => default.to_string(),
    }
}

/// Returns the prompt and whether it is a dedicated OCR model's fixed prompt.
fn pick_prompt(model: &str, configured: &str) -> (String, bool) {
    if !configured.is_empty() && configured.to_lowercase() != "auto" {
        return (configured.replace("\\n", "\n"), false);
    }
    let base = model.rsplit('/').next().unwrap_or("").to_lowercase();
    for (family, prompt) in OCR_MODEL_PROMPTS {
        if base.starts_with(family) {
            return (prompt.to_string(), true);
        }
    }
    (GENERAL_PROMPT.to_string(), false)
}

fn parse_timeout(s: &str) -> f64 {
    match s.parse::<f64>() {
        // Upper bound keeps Duration::from_secs_f64 from panicking.
        Ok(t) if t.is_finite() && t > 0.0 => t.min(1e9),
        _ => DEFAULT_TIMEOUT,
    }
}

// ---- proxy (same rules as Python's urllib: lowercase var wins, no_proxy) ----

fn env_any_case(name: &str) -> Option<String> {
    [name.to_lowercase(), name.to_uppercase()]
        .iter()
        .find_map(|k| env::var(k).ok().filter(|v| !v.is_empty()))
}

/// Whether `authority` (host or host:port) is excluded by a no_proxy list.
fn bypass_proxy(no_proxy: &str, authority: &str) -> bool {
    if no_proxy.trim() == "*" {
        return true;
    }
    let host = authority.to_lowercase();
    let host_only = match host.rsplit_once(':') {
        Some((h, port)) if port.bytes().all(|b| b.is_ascii_digit()) => h.to_string(),
        _ => host.clone(),
    };
    no_proxy
        .split(',')
        .map(|n| strip(n).trim_start_matches('.').to_lowercase())
        .filter(|n| !n.is_empty())
        .any(|name| {
            [&host_only, &host].iter().any(|h| {
                *h == &name || (h.len() > name.len() + 1 && h.ends_with(&format!(".{name}")))
            })
        })
}

fn proxy_for(url: &str) -> Option<String> {
    let (scheme, rest) = url.split_once("://")?;
    let proxy = env_any_case(&format!("{}_proxy", scheme.to_lowercase()))?;
    let authority = rest.split(['/', '?', '#']).next()?;
    let authority = authority.rsplit('@').next()?;
    if let Some(np) = env_any_case("no_proxy")
        && bypass_proxy(&np, authority)
    {
        return None;
    }
    Some(proxy)
}

// ---- HTTP ----

enum Fail {
    /// Server answered with an error status: code and the start of the body.
    Http(u16, String),
    /// Could not connect, timed out, connection dropped.
    Net(String),
    /// Answer was not what we expected.
    Reply(String),
}

struct Client {
    agent: ureq::Agent,
}

impl Client {
    fn new(url: &str, timeout: f64) -> Result<Self, Fail> {
        let t = Duration::from_secs_f64(timeout);
        // Per-operation timeouts, like Python's socket timeout.
        let mut b = ureq::AgentBuilder::new()
            .timeout_connect(t)
            .timeout_read(t)
            .timeout_write(t);
        if let Some(p) = proxy_for(url) {
            let proxy =
                ureq::Proxy::new(&p).map_err(|e| Fail::Net(format!("bad proxy '{p}': {e}")))?;
            b = b.proxy(proxy);
        }
        Ok(Client { agent: b.build() })
    }

    fn post(&self, url: &str, payload: &Value, headers: &[(&str, String)]) -> Result<Value, Fail> {
        let mut req = self.agent.post(url).set("Content-Type", "application/json");
        for (k, v) in headers {
            req = req.set(k, v);
        }
        match req.send_string(&payload.to_string()) {
            Ok(resp) => {
                let mut body = Vec::new();
                resp.into_reader()
                    .take(MAX_REPLY)
                    .read_to_end(&mut body)
                    .map_err(|e| Fail::Net(e.to_string()))?;
                serde_json::from_slice(&body).map_err(|e| Fail::Reply(e.to_string()))
            }
            Err(ureq::Error::Status(code, resp)) => {
                let mut body = Vec::new();
                let _ = resp.into_reader().take(64 * 1024).read_to_end(&mut body);
                let detail: String = String::from_utf8_lossy(&body).chars().take(300).collect();
                Err(Fail::Http(code, detail))
            }
            Err(ureq::Error::Transport(t)) => Err(Fail::Net(t.to_string())),
        }
    }
}

/// A JSON string, or "" for null/missing; anything else is an error.
fn text_of(v: Option<&Value>, what: &str) -> Result<String, Fail> {
    match v {
        None | Some(Value::Null) => Ok(String::new()),
        Some(Value::String(s)) => Ok(s.clone()),
        Some(other) => Err(Fail::Reply(format!("{what} is not text: {other}"))),
    }
}

fn ask_ollama(
    c: &Client,
    endpoint: &str,
    model: &str,
    prompt: &str,
    image_b64: &str,
    ocr_model: bool,
) -> Result<String, Fail> {
    let mut payload = json!({
        "model": model,
        "messages": [{"role": "user", "content": prompt, "images": [image_b64]}],
        "stream": false,
        "keep_alive": "5m",
        // Deterministic transcription; cap output so a looping model ends.
        "options": {"temperature": 0, "top_p": 1, "num_predict": 4096, "num_ctx": 8192},
    });
    if !ocr_model {
        payload["think"] = json!(false); // skip reasoning on thinking models
    }
    let url = format!("{}/api/chat", endpoint.trim_end_matches('/'));
    let data = match c.post(&url, &payload, &[]) {
        // Older ollama or a model without thinking support may reject "think".
        Err(Fail::Http(400, _)) if payload.get("think").is_some() => {
            payload.as_object_mut().unwrap().remove("think");
            c.post(&url, &payload, &[])?
        }
        r => r?,
    };
    let obj = data
        .as_object()
        .ok_or_else(|| Fail::Reply(format!("expected a JSON object, got {data}")))?;
    match obj.get("message") {
        None => {
            if let Some(Value::String(err)) = obj.get("error") {
                return Err(Fail::Reply(err.clone()));
            }
            Ok(String::new())
        }
        Some(Value::Object(m)) => text_of(m.get("content"), "message.content"),
        Some(other) => Err(Fail::Reply(format!("message is not an object: {other}"))),
    }
}

fn ask_openai(
    c: &Client,
    endpoint: &str,
    model: &str,
    prompt: &str,
    image_b64: &str,
    key: &str,
) -> Result<String, Fail> {
    let payload = json!({
        "model": model,
        "temperature": 0,
        "max_tokens": 4096,
        "messages": [{
            "role": "user",
            "content": [
                {"type": "text", "text": prompt},
                {"type": "image_url", "image_url": {"url": format!("data:image/png;base64,{image_b64}")}},
            ],
        }],
    });
    let headers: Vec<(&str, String)> = if key.is_empty() {
        vec![]
    } else {
        vec![("Authorization", format!("Bearer {key}"))]
    };
    let url = format!("{}/chat/completions", endpoint.trim_end_matches('/'));
    let data = c.post(&url, &payload, &headers)?;
    let content = data
        .get("choices")
        .and_then(|v| v.get(0))
        .and_then(|v| v.get("message"))
        .and_then(|v| v.as_object())
        .and_then(|m| m.get("content"))
        .ok_or_else(|| Fail::Reply("missing choices[0].message.content".into()))?;
    text_of(Some(content), "choices[0].message.content")
}

// ---- output cleanup ----

// `\s` plus U+001C..U+001F, to match Python's `\s`.
static GROUNDING_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?s)<\|ref\|>.*?<\|/ref\|>|<\|det\|>.*?<\|/det\|>|<\|/?grounding\|>").unwrap()
});
static THINK_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?s)<think>.*?</think>").unwrap());
static WRAPPING_FENCE_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?s)\A```(?:markdown|md|text|plaintext)?[\s\x1c-\x1f]*\n(.*)\n```[\s\x1c-\x1f]*\z")
        .unwrap()
});
static DISPLAY_MATH_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?s)\\\[(.+?)\\\]").unwrap());
static INLINE_MATH_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?s)\\\((.+?)\\\)").unwrap());
static BLANK_RUN_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\n{3,}").unwrap());

fn clean(text: &str) -> String {
    let text = THINK_RE.replace_all(text, "");
    let text = GROUNDING_RE.replace_all(&text, "");
    let mut text = strip(&text).to_string();
    // A model sometimes wraps the whole answer in one ```markdown fence.
    if let Some(m) = WRAPPING_FENCE_RE.captures(&text) {
        let inner = &m[1];
        if !inner.contains("```") {
            text = strip(inner).to_string();
        }
    }
    // One maths style for every model: \[..\] -> $$..$$, \(..\) -> $..$
    let text = DISPLAY_MATH_RE.replace_all(&text, |c: &Captures| format!("$${}$$", strip(&c[1])));
    let text = INLINE_MATH_RE.replace_all(&text, |c: &Captures| format!("${}$", strip(&c[1])));
    // Stop runaway repetition (same line many times in a row).
    let mut out: Vec<&str> = Vec::new();
    let mut last: Option<&str> = None;
    let mut run = 0;
    for line in text.split('\n') {
        run = if last == Some(line) && !strip(line).is_empty() {
            run + 1
        } else {
            1
        };
        last = Some(line);
        if run <= 3 {
            out.push(line);
        }
    }
    let text = out.join("\n");
    let text = BLANK_RUN_RE.replace_all(&text, "\n\n");
    strip(&text).to_string()
}

fn run() -> Result<String, String> {
    let args: Vec<_> = env::args_os().collect();
    if args.len() != 2 || !Path::new(&args[1]).is_file() {
        return Err("usage: hqf-ocr IMAGE".into());
    }
    let path = Path::new(&args[1]);
    let provider = env_or("HQF_OCR_PROVIDER", "ollama").to_lowercase();
    let Some(default) = default_endpoint(&provider) else {
        return Err(format!(
            "unknown OCR provider '{provider}' (use ollama or openai)"
        ));
    };
    let endpoint = env_or("HQF_OCR_ENDPOINT", default);
    let model = env_or("HQF_OCR_MODEL", "deepseek-ocr:3b");
    let (prompt, ocr_model) = pick_prompt(&model, &env_or("HQF_OCR_PROMPT", "auto"));
    let timeout = parse_timeout(&env_or("HQF_OCR_TIMEOUT", "120"));

    let bytes = fs::read(path).map_err(|e| format!("cannot read {}: {e}", path.display()))?;
    let image_b64 = base64::engine::general_purpose::STANDARD.encode(bytes);

    let result = Client::new(&endpoint, timeout).and_then(|c| {
        if provider == "ollama" {
            ask_ollama(&c, &endpoint, &model, &prompt, &image_b64, ocr_model)
        } else {
            let key_env = env_or("HQF_OCR_API_KEY_ENV", "");
            // The key itself is used as-is (not trimmed).
            let key = if key_env.is_empty() {
                String::new()
            } else {
                env::var(&key_env).unwrap_or_default()
            };
            ask_openai(&c, &endpoint, &model, &prompt, &image_b64, &key)
        }
    });
    match result {
        Ok(raw) => Ok(clean(&raw)),
        Err(Fail::Http(code, detail)) => Err(format!("{provider} returned HTTP {code}: {detail}")),
        Err(Fail::Net(e)) => Err(format!("could not reach {provider} at {endpoint}: {e}")),
        Err(Fail::Reply(e)) => Err(format!("unexpected reply from {provider}: {e}")),
    }
}

fn main() -> ExitCode {
    match run() {
        Ok(text) => {
            let mut out = io::stdout().lock();
            if out
                .write_all(text.as_bytes())
                .and_then(|_| out.flush())
                .is_err()
            {
                return ExitCode::FAILURE;
            }
            ExitCode::SUCCESS
        }
        Err(msg) => {
            eprintln!("{msg}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn strips_think_and_grounding() {
        assert_eq!(
            clean("<think>\nhmm\n</think>\n<|ref|>a<|/ref|><|det|>[1,2]<|/det|>Hello"),
            "Hello"
        );
        assert_eq!(clean("<|grounding|>x<|/grounding|>"), "x");
    }

    #[test]
    fn unwraps_outer_fence_only() {
        assert_eq!(clean("```markdown\n# Hi\ntext\n```"), "# Hi\ntext");
        assert_eq!(clean("```\nplain\n```  "), "plain");
        // Inner fence present: leave it alone.
        let nested = "```md\na\n```py\nx\n```\n```";
        assert_eq!(clean(nested), nested);
        // Language fence (real code) stays.
        assert_eq!(clean("```python\nx = 1\n```"), "```python\nx = 1\n```");
    }

    #[test]
    fn normalises_maths() {
        assert_eq!(
            clean(r"a \( x^2 \) b \[ \frac{1}{2} \]"),
            "a $x^2$ b $$\\frac{1}{2}$$"
        );
        assert_eq!(clean("\\[\n y \n\\]"), "$$y$$");
    }

    #[test]
    fn cuts_repeats_and_blank_runs() {
        assert_eq!(clean("a\na\na\na\na\nb"), "a\na\na\nb");
        assert_eq!(clean("a\n\n\n\n\nb"), "a\n\nb");
    }

    #[test]
    fn prompt_choice() {
        assert_eq!(
            pick_prompt("deepseek-ocr:3b", "auto"),
            ("Convert the document to markdown.".into(), true)
        );
        assert!(pick_prompt("hf.co/x/DeepSeek-OCR", "AUTO").1);
        assert_eq!(
            pick_prompt("qwen2.5vl:7b", "auto"),
            (GENERAL_PROMPT.into(), false)
        );
        assert_eq!(
            pick_prompt("deepseek-ocr", "one\\ntwo"),
            ("one\ntwo".into(), false)
        );
    }

    #[test]
    fn timeout_parse() {
        assert_eq!(parse_timeout("30"), 30.0);
        assert_eq!(parse_timeout("2.5"), 2.5);
        for bad in ["x", "0", "-1", "nan", "inf"] {
            assert_eq!(parse_timeout(bad), DEFAULT_TIMEOUT);
        }
    }

    #[test]
    fn no_proxy_rules() {
        assert!(bypass_proxy("*", "example.com"));
        assert!(bypass_proxy("localhost,127.0.0.1", "localhost:11434"));
        assert!(bypass_proxy(" .example.com ", "api.example.com"));
        assert!(bypass_proxy("example.com", "EXAMPLE.com:443"));
        assert!(!bypass_proxy("example.com", "badexample.com"));
        assert!(!bypass_proxy("", "localhost"));
    }
}
