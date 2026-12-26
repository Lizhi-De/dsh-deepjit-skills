# deepjit-list-files

List files in a directory using PowerShell Get-ChildItem.

## Trigger

User asks to list directory contents: "列出目录下的文件", "列出文件夹", "list files in directory", "show directory contents".

## Steps

1. Use `pwsh Get-ChildItem -Path <DIR> -Name` for compact output
2. Use `pwsh Get-ChildItem -Path <DIR> | Select-Object Name,Length,LastWriteTime | Format-Table -AutoSize` for detailed output
3. Summarize with count and total size when there are many files

## Parameters

- `DIR`: The target directory path (e.g. `D:\Codex\deliver`)
- Optionally filter by extension: `Get-ChildItem -Path <DIR> -Filter "*.md"`

## Example

```
用户: 列出 D:\Codex 下的所有文件夹
→ pwsh Get-ChildItem -Path D:\Codex -Directory -Name | Sort-Object
```

## Source

Auto-compiled by DeepJIT from 9+ observed sessions (file-listing workflow pattern).