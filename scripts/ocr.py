#!/usr/bin/env python3
# Copyright (c) 2026 Ronin-CK
#
# This source code is licensed under the MIT license found in the
# LICENSE file in the root directory of this source tree.
"""OCR a screenshot with a local or remote vision model and print the text.

Usage: ocr.py IMAGE

Config comes from env vars (shell.qml fills them from config.toml [ocr]):
  HQF_OCR_PROVIDER  "ollama" (default) or "openai" (any OpenAI-compatible
                    server: llama.cpp, LM Studio, vLLM, OpenRouter, OpenAI...)
  HQF_OCR_ENDPOINT  default http://localhost:11434 (ollama) /
                    http://localhost:8080/v1 (openai)
  HQF_OCR_MODEL     default deepseek-ocr:3b
  HQF_OCR_PROMPT    "auto" (default) picks the right prompt for the model
  HQF_OCR_API_KEY_ENV  name of the env var holding an API key (openai only)
  HQF_OCR_TIMEOUT   seconds, default 120

Prints the text on stdout. Exit 1 + message on stderr on failure.
Standard library only.
"""

import base64
import json
import os
import re
import sys
import urllib.error
import urllib.request

# Vision LLMs follow instructions, so tell them exactly what "good OCR" means.
GENERAL_PROMPT = """Transcribe all text in this image. Output ONLY the transcribed text: no preamble, no explanation, no description of the image.

Rules:
- Keep the original reading order, line breaks, paragraphs, lists and indentation.
- Text in a monospaced font (source code, terminal output, shell sessions, config files, logs) goes in a fenced code block. Add a language tag when it is clear (python, bash, json, ...; use console for a terminal session that shows prompts). Copy whitespace, indentation and symbols exactly.
- Mathematics (formulas, equations, Greek letters, math-font symbols, sub/superscripts) is written as LaTeX: inline $...$ and display $$...$$, using proper commands such as \\frac, \\sum, \\int, \\sqrt, \\mathbb{R}, \\mathbf, \\mathcal.
- Tables become Markdown tables.
- Use Markdown headings, bold and italics only where the text is clearly styled that way.
- Do not translate, fix spelling, summarise or add anything. Write [illegible] for unreadable parts.
- If there is no text in the image, output nothing."""

# DeepSeek-OCR is trained on fixed task prompts and ignores free-form
# instructions (and is sensitive to exact punctuation). Its markdown mode
# already emits LaTeX for maths and fenced blocks for code.
OCR_MODEL_PROMPTS = {
    "deepseek-ocr": "Convert the document to markdown.",
}

DEFAULT_ENDPOINTS = {
    "ollama": "http://localhost:11434",
    "openai": "http://localhost:8080/v1",
}


def env(name, default=""):
    val = os.environ.get(name, "").strip()
    return val if val else default


def pick_prompt(model, configured):
    if configured and configured.lower() != "auto":
        return configured.replace("\\n", "\n")
    base = model.split("/")[-1].lower()
    for family, prompt in OCR_MODEL_PROMPTS.items():
        if base.startswith(family):
            return prompt
    return GENERAL_PROMPT


def post(url, payload, headers, timeout):
    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json", **headers},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.load(resp)


def ask_ollama(endpoint, model, prompt, image_b64, timeout, ocr_model):
    payload = {
        "model": model,
        "messages": [{"role": "user", "content": prompt, "images": [image_b64]}],
        "stream": False,
        "keep_alive": "5m",
        # Deterministic transcription; cap output so a looping model ends.
        "options": {"temperature": 0, "top_p": 1, "num_predict": 4096, "num_ctx": 8192},
    }
    if not ocr_model:
        payload["think"] = False  # skip reasoning on thinking models
    url = endpoint.rstrip("/") + "/api/chat"
    try:
        data = post(url, payload, {}, timeout)
    except urllib.error.HTTPError as e:
        # Older ollama or a model without thinking support may reject "think".
        if e.code == 400 and "think" in payload:
            del payload["think"]
            data = post(url, payload, {}, timeout)
        else:
            raise
    return data.get("message", {}).get("content", "")


def ask_openai(endpoint, model, prompt, image_b64, timeout, key):
    payload = {
        "model": model,
        "temperature": 0,
        "max_tokens": 4096,
        "messages": [{
            "role": "user",
            "content": [
                {"type": "text", "text": prompt},
                {"type": "image_url", "image_url": {"url": "data:image/png;base64," + image_b64}},
            ],
        }],
    }
    headers = {"Authorization": "Bearer " + key} if key else {}
    data = post(endpoint.rstrip("/") + "/chat/completions", payload, headers, timeout)
    return data["choices"][0]["message"]["content"] or ""


GROUNDING_RE = re.compile(r"<\|ref\|>.*?<\|/ref\|>|<\|det\|>.*?<\|/det\|>|<\|/?grounding\|>", re.S)
THINK_RE = re.compile(r"<think>.*?</think>", re.S)
WRAPPING_FENCE_RE = re.compile(r"^```(?:markdown|md|text|plaintext)?\s*\n(.*)\n```\s*$", re.S)


def clean(text):
    text = THINK_RE.sub("", text)
    text = GROUNDING_RE.sub("", text)
    text = text.strip()
    # A model sometimes wraps the whole answer in one ```markdown fence.
    m = WRAPPING_FENCE_RE.match(text)
    if m and "```" not in m.group(1):
        text = m.group(1).strip()
    # One maths style for every model: \[..\] -> $$..$$, \(..\) -> $..$
    text = re.sub(r"\\\[(.+?)\\\]", lambda m: "$$" + m.group(1).strip() + "$$", text, flags=re.S)
    text = re.sub(r"\\\((.+?)\\\)", lambda m: "$" + m.group(1).strip() + "$", text, flags=re.S)
    # Stop runaway repetition (same line many times in a row).
    out, last, run = [], None, 0
    for line in text.split("\n"):
        run = run + 1 if line == last and line.strip() else 1
        last = line
        if run <= 3:
            out.append(line)
    text = "\n".join(out)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()


def main():
    if len(sys.argv) != 2 or not os.path.isfile(sys.argv[1]):
        print("usage: ocr.py IMAGE", file=sys.stderr)
        return 1
    provider = env("HQF_OCR_PROVIDER", "ollama").lower()
    if provider not in DEFAULT_ENDPOINTS:
        print(f"unknown OCR provider '{provider}' (use ollama or openai)", file=sys.stderr)
        return 1
    endpoint = env("HQF_OCR_ENDPOINT", DEFAULT_ENDPOINTS[provider])
    model = env("HQF_OCR_MODEL", "deepseek-ocr:3b")
    prompt = pick_prompt(model, env("HQF_OCR_PROMPT", "auto"))
    ocr_model = prompt != GENERAL_PROMPT and env("HQF_OCR_PROMPT", "auto").lower() == "auto"
    try:
        timeout = float(env("HQF_OCR_TIMEOUT", "120"))
    except ValueError:
        timeout = 120.0

    with open(sys.argv[1], "rb") as f:
        image_b64 = base64.b64encode(f.read()).decode()

    try:
        if provider == "ollama":
            raw = ask_ollama(endpoint, model, prompt, image_b64, timeout, ocr_model)
        else:
            key_env = env("HQF_OCR_API_KEY_ENV")
            raw = ask_openai(endpoint, model, prompt, image_b64, timeout, os.environ.get(key_env, "") if key_env else "")
    except urllib.error.HTTPError as e:
        detail = e.read().decode(errors="replace")[:300]
        print(f"{provider} returned HTTP {e.code}: {detail}", file=sys.stderr)
        return 1
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        print(f"could not reach {provider} at {endpoint}: {e}", file=sys.stderr)
        return 1
    except (KeyError, IndexError, ValueError) as e:
        print(f"unexpected reply from {provider}: {e}", file=sys.stderr)
        return 1

    sys.stdout.write(clean(raw))
    return 0


if __name__ == "__main__":
    sys.exit(main())
