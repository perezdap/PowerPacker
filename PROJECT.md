# PowerPacker Project Status

## Objective
Evolve PowerPacker into an **Agent-Native Framework** that leverages the intelligence of AI Agents (e.g., Gemini CLI) to autonomously generate, validate, and assemble full **PSADT v4** deployment packages from simple Markdown definitions.

## Pivot (Agent-Native Paradigm)
The project originally began as a heavy PowerShell orchestrator that manually queried LLM APIs (`Invoke-LLMGenerate`), managed API keys, and wrapped WinGet CLI (`Get-WingetMcpData`). 

We have removed most of this complexity. The AI Agent now serves as the execution engine, using native CLI tooling (`gh`, `winget`) plus the local AST validator (`Test-PSADTAst.ps1`) to double-check its own code and assemble a ready-to-run artifact.

## Status
- [x] Deleted legacy API orchestration (`Build-PowerPackerPackage.ps1`, `Invoke-LLMGenerate.ps1`).
- [x] Deleted legacy data collection (`Get-WingetMcpData.ps1`).
- [x] Restructured `README.md` as a Human-in-the-Loop Operator's Manual.
- [x] Restructured `AGENTS.md` as an AI-Native Technical Specification.
- [x] Maintained the strict PowerShell AST validator (`Test-PSADTAst.ps1`) for Agent self-correction.
- [x] Added `New-PowerPackerPackage` to assemble a PSADT v4 template, generated entry script, and downloaded installer into a single artifact.
- [x] Fixed scope-aware WinGet metadata so `artifact-metadata.json` matches the actual scoped installer downloaded into `Files\`.
- [x] Added documentation-sync expectations so agents review `README.md`, `PROJECT.md`, and `AGENTS.md` after package builds and framework changes.
- [x] Replaced the ignored repo-level `Build\` scratch usage with a tracked `Examples\DeployScripts\` folder for reusable reference scripts.
- [x] Simplified testing guidance to rely on built-in PSADT execution from the generated artifact instead of custom sandbox/local test helpers.
- [x] Added WinGet architecture policy support (`auto` / `native` / locked arches), per-architecture metadata (`MetadataSchemaVersion` 2), SHA256 verification after download, and AST guidance for metadata-driven installer selection.
- [x] Added structured WinGet YAML manifest parsing (`Get-WingetManifest`, `ConvertFrom-WingetManifest`, single-pass architecture resolution, built-in YAML fallback, and enriched `artifact-metadata.json` with switches, return codes, ARP identity, MSIX `PackageFamilyName`, ZIP nested paths, and dependencies).

## Recent Lessons
- WinGet scope must be applied consistently across both metadata lookup and installer download. VS Code exposed this by returning different user and machine installer URLs.
- Artifact verification needs to compare three things together: the downloaded installer in `Files\`, the saved WinGet manifest, and `artifact-metadata.json`.
- The current AST validator is stricter than typical PSADT style and expects `Close-ADTSession` after `catch`, not inside `finally`.
- Durable lessons should be written back into both human-facing docs and agent-facing instructions, not left buried in a single artifact or chat session.
- Reusable deploy scripts should not live in an ignored repo folder. If a script is worth keeping, commit it under `Examples\DeployScripts\`.
- In `microsoft/winget-pkgs`, parent package folders (such as `Microsoft.VisualStudioCode`) can contain sibling sub-package directories (such as `Insiders` or `CLI`) alongside version directories; version selection must filter for version-shaped names and verify YAML files exist.

## Architecture
- **Framework Elements:**
  - `AGENTS.md` (System Prompt / Rules)
  - `Definitions/` (Markdown Intent)
  - `Examples/DeployScripts/` (Tracked reference deploy scripts, including `multi-arch.installer.example.ps1` for architecture-aware installs)
  - `Private/Test-PSADTAst.ps1` (Local Tool / Validation)
  - `.vscode/mcp.json.example` (Optional WinGet STDIO Integration)
  - `Public/New-PowerPackerPackage.ps1` (PSADT + installer artifact assembly)
  - `Public/Get-WingetManifest.ps1` (structured WinGet YAML manifest resolution from local paths or `microsoft/winget-pkgs`)

## To-Do
- [ ] Add more granular AST validation rules for complex registry detections.
- [ ] Create a library of example definitions for complex installers (e.g., Python, Docker).
- [ ] Refine `AGENTS.md` based on real-world Agent generation tests.
- [ ] Add artifact compression/signing options for distribution workflows.
