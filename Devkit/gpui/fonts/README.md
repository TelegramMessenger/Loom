# Fonts of the Linux client

IBM Plex Sans 3.005, unmodified, from the official release [`@ibm/plex-sans@1.1.0`](https://github.com/IBM/plex/releases/tag/%40ibm%2Fplex-sans%401.1.0) (`ibm-plex-sans.zip`, folder `fonts/complete/ttf`). The licence is the SIL Open Font License in [license.txt](license.txt). Only the Linux build includes them; macOS and Windows use their system fonts for letters.

`medium` text has a face of its own. IBM Plex Sans Variable would be smaller, but it has no Cyrillic and no Greek.

SHA-256:

```
a9c6ef9942c49e49d11e11a6dacc0b3a087978757e9b22a06b8ac22a6400fb15  IBMPlexSans-Italic.ttf
331c8639d7598b2cde62a911a71db195e30cb655cd6bdf2e324a7e984955f907  IBMPlexSans-Medium.ttf
975dcda37d80f038dcd143c22e33ca2d97a0cc5a929aace1c749153b0fe1afa5  IBMPlexSans-Regular.ttf
a20caf8286023a6a7a85e40b1d2a4ae9fc3e3b1f9eda8f4c542dd4986af67bb1  IBMPlexSans-SemiBold.ttf
147106b619423a82b40f6d64bace074ad5b786e59f48023bda69d63b1755fb82  IBMPlexSans-SemiBoldItalic.ttf
91c25c350d3cac39da2736d74f7ba37ef648f5237a4e330a240615bc8d8c4360  license.txt
```

# Country flags of the Windows client

The emoji font of Windows has no country flags: it shows 🇩🇪 as the letters "DE". `LoomFlags.ttf` holds only the 259 flags of Noto Color Emoji, as flat color layers (`COLR` version 0) that DirectWrite draws. Only text with such a pair of letters asks for it, and only the Windows build includes it. The licence is the SIL Open Font License in [flags-license.txt](flags-license.txt).

[flags.py](flags.py) makes it from [`2D/fonts/Noto-COLRv1.ttf`](https://github.com/googlefonts/noto-emoji/blob/v2026-09-24-unicode18_0/2D/fonts/Noto-COLRv1.ttf) of the release v2026-09-24-unicode18_0 with fontTools 4.69.1: `python flags.py Noto-COLRv1.ttf LoomFlags.ttf`. It leaves out the soft shading over the cloth and shapes under 16 of 1,024 units.

SHA-256:

```
b8e25ea68db82f9e4d0aee921f4420be2be39887bd5c893a2ad98710531f9d0c  Noto-COLRv1.ttf
145bda48f2d9344240026fec631423685a54ee1cd8ae9cd570641f0e53d85b7d  LoomFlags.ttf
```
