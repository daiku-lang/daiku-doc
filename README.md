# daiku-doc

Creates reference pages for a dub package from its documentation comments. The pages are written by the Ddoc
mode of the compiler. This tool adds tables of the ports, an outline, icons, groups, links and a search, which also work
if the pages are opened from the disk.

```sh
# In the directory of a package. The result is build/doc/index.html.
dub run daiku-doc

# All options
dub run daiku-doc -- --help
```

The [documentation of the D standard library](https://daiku-lang.github.io/daiku-doc/) is a demo, see `demo/phobos`.

The compiler has to be compatible with LDC. Hardware descriptions need the compiler of Daiku.

`theme/simple.css` is [Simple.css](https://simplecss.org), see `theme/simple.css.license`.

`theme/icons.css` contains icons of the [Visual Studio Code Icons](https://github.com/microsoft/vscode-codicons),
Copyright (c) Microsoft Corporation, which are licensed under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

The fonts Noto Sans and Noto Sans Mono, Copyright 2022 The Noto Project Authors, are licensed under the SIL Open Font
License 1.1, see `theme/noto.license`. They only contain the letters of Western European languages.
