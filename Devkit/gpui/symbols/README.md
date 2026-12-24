# Symbols of the Linux and Windows client

Pictures for the names of SF Symbols that documents use (`Image("star.fill")`, `.symbol(size:weight:)`). They are drawn from [Phosphor Icons](https://phosphoricons.com) `@phosphor-icons/core@2.1.1` (npm package `core-2.1.1.tgz`, folder `assets`), unmodified outlines, under the MIT licence in [license.txt](license.txt). No outline of Apple's SF Symbols is used or traced: [names.tsv](names.tsv) only says which Phosphor icon stands for which name (`near` marks a looser match). A name that is not in the table has no picture and `symbolAvailable` is false. macOS draws the system's own symbols.

`light`, `regular` and `bold` outlines are used for weights up to 300, 400 to 500 and 600 and over. Names ending in `.fill` use the solid icon and grow a stroke for the heavier weights.

SHA-256 of the package: `313332be6190b724da24107addd781799b48bf76b13963f24501112ffe1baadd`

Regenerate `../src/desktop/media/symbol_set.rs` with the folder `assets` of that package:

```sh
python3 -I build.py <package>/assets names.tsv ../src/desktop/media/symbol_set.rs
```
