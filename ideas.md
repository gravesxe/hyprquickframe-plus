things to think about adding (notes written by gravesxe, user):

- adding config to change which format screenshots are taken in, powered by imagemagick:
    - BMP, DIB, PNG, APNG, MNG, GIF, WebP, AVIF, HEIF, HEIC, HIF, JXL, JP2, J2K, JPF, JPX, JXR, HDP, WDP, BPG, FLIF, QOI, TIFF, TIF, BigTIFF, BTF, TGA, TARGA, PCX, PPM, PGM, PBM, PNM, PAM, IFF, ILBM, LBM, SUN, RAS, SGI, RGB, RGBA, BW, XBM, XPM, WBMP, ICO, CUR, ICNS, FAX, G3, G4, JBIG, JBIG2, JB2, DjVu, DJV, EXR, HDR, RGBE, PFM, DPX, CIN, DNG, CR2, CR3, CRW, NEF, NRW, ARW, SRF, SR2, RAF, ORF, RW2, RAW, PEF, SRW, 3FR, FFF, IIQ, X3F, ERF, MRW, DCR, KDC, RWL, DDS, KTX, KTX2, ASTC, PVR, PKM, VTF, BLP, PSD, PSB, XCF, KRA, ORA, CLIP, AFPHOTO, PDN, CPT, PSP, PSPIMAGE, MDP, SAI, SAI2, PROCREATE, DICOM, DCM, NIfTI, NII, MINC, MNC, FITS, FIT, FTS, GeoTIFF, ECW, MrSID, SID, IMG, HDF, HDF5, H5, MPO, JPS, PNS, ART, PIC, PICT, PCT, MAC, PI1, PI2, PI3, PC1, PC2, PC3, NEO, KOA, KLA, SCR, TIM, SIXEL, SIX (basically any image format that is applicable and supported by imagemagick. i want wide range of compatibility and availability. if the user wants a niche format, whos to say they cant have it?)
    - last option: quickshell gui interface asking user which format every time (gui should probably only include top 20 most used bitmap formats, as a gui with that many options would probably be overwhelming, but all available ones should still be available to put in the config because why not)
- having config language for preferences be in yaml
- adding home manager config for everything in the yaml file
- for ocr py script, automatically removing things like white spaces, double spaces, spaces at beginning or end
- rewriting python scripts in rust (if suitable and better)
- configurable to use other image search engines, not just google lens, or a gui to select any number of them or all in quickshell
- default theme or integration with theming colour apps (i still need to find some)
