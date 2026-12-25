# lf2crlf

A small PowerShell script that normalizes line endings to CRLF (Windows style) across a project, driven by a single `config.yaml`.

- Converts LF and lone CR to CRLF; files already using CRLF are left untouched
- Per-project configuration by name: root directory, optional extension filter, gitignore-style exclusions
- Two-step workflow: review the file list, then confirm with `y` (or pass `-Apply` to skip the prompt)
- Preserves file encoding and BOM presence (UTF-8 / UTF-16 / UTF-32, with or without BOM)
- No external modules — a minimal YAML parser is bundled

## Requirements

- Windows PowerShell 5.1 or later (`pwsh` 7+ also works)
- No extra modules or packages

## Usage

Put `config.yaml` next to `lf2crlf.ps1` and define your projects:

```yaml
my-project:
  root: 'C:\path\to\your\project'
  include:            # optional; omit to convert all files
    - .md
    - .cs
  exclude:            # optional; gitignore-style
    - node_modules/
    - bin/
    - obj/
    - '*.min.js'
    - '!README.md'
```

Then run:

```powershell
.\lf2crlf.ps1                              # list all projects in config.yaml
.\lf2crlf.ps1 -Project my-project          # list files to convert, then ask [y/n]
.\lf2crlf.ps1 -Project my-project -Apply   # convert without prompting
```

## Configuration

| Field     | Required | Description |
| --------- | -------- | ----------- |
| `root`    | yes      | Project root directory. Relative paths are resolved against the script directory. |
| `include` | no       | Extensions to convert, with or without the leading dot. Omit to convert **all** files. |
| `exclude` | no       | Exclusion rules, gitignore-style. |

### `exclude` pattern syntax

- `*`, `?`, `**` — wildcards (`*` does not cross `/`)
- `dir/` — matches a directory and everything under it at any depth
- `/name` — anchored to the project root
- `!pattern` — re-include a previously excluded path; later rules override earlier ones
- `#` — comment line

## Notes

- The bundled YAML parser supports only the subset used by `config.yaml`: top-level project keys, indented `root` / `include` / `exclude` fields, `-` list items (block lists or inline `[a, b]`), single/double quotes, and `#` comments. Anchors, multi-line strings, and nested objects are not supported.
- Encoding is detected from the BOM. Files without a BOM are read and written as UTF-8 without adding one.
- Hidden files are not scanned.

## License

[MIT](LICENSE)
