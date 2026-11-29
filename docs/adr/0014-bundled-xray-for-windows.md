# Bundle the pinned Xray core in the Windows ZIP

Date: 2026-11-29

The portable preview must work with its pinned Xray core after extraction. Package the runtime beside the executable from the verified Xray release fixture. Include the four runtime files and the two upstream license files. The packager and archive verifier check these files against the package pins. The application checks the runtime file hashes before returning the bundled executable to the backend, rule validator, or inspector.

An explicit developer comparison executable still takes precedence. For ordinary use, a missing or damaged bundle falls back to a verified per-user installation. The existing Settings installer remains available when neither copy verifies. Debug and ordinary Flutter runner builds can use the per-user installer. The portable ZIP adds the verified runtime without writing to the user's app storage during startup.

Bundling adds to the ZIP size and makes the packager depend on the pinned build fixture. Downloading on first use would keep the archive smaller and require GitHub access on the target machine. The bundled Xray, Wintun, and rule data retain their upstream terms. [Xray source](https://github.com/XTLS/Xray-core/tree/v26.10.31) [Asset provenance](https://github.com/XTLS/Xray-core/blob/v26.10.31/.github/workflows/scheduled-assets-update.yml) [Rule data sources and licenses](https://github.com/XTLS/Xray-rules-dat)
