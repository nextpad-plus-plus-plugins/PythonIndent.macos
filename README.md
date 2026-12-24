# Python Indent for Nextpad++ (macOS)

macOS port of the Windows Notepad++ plugin **Python Indent** (fmorbini/npp-plugins,
license granted by the author by email 2026-12-24). After pressing Enter in a
Python document, if the previous line starts with a clause header
(`if`/`elif`/`else`/`for`/`while`/`try`/`except`/`finally`/`with`/`def`/`class`/
`match`/`case`, incl. `async` forms), the new line gets one extra indent level;
otherwise the previous line's indent characters are copied exactly (only when
they differ — the host's own maintain-indent is left alone).

Menu: **Plugins ▸ Python Indent ▸ Enable** (checkmark, saved to
`plugins/Config/Python Indent.ini`, same key as the Windows build).
Off by default, as on Windows.

The Windows NppUtils helper library is not ported (its constructor needs
`NPPM_CREATESCINTILLAHANDLE`); the plugin core is re-expressed directly against
the plugin interface. No 1.1.5-only API — works on host 1.1.3+.

## Build

```sh
cmake -B build -DCMAKE_BUILD_TYPE=Release
make -C build -j8
make -C build install   # → ~/Library/Application Support/Nextpad++/plugins/PythonIndent/
```
