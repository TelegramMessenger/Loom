# A Windows app on Loom

A SwiftPM executable that shows one Loom document in a window: a field, a button and a long list, all reachable with Tab and a screen reader.

## Build

You need Swift, Visual Studio with the C++ x64 tools, the Windows SDK, and `LoomGraphics` and `LoomWinRT` checked out beside Loom, with `LoomGraphics\build.cmd` run once.

```powershell
pwsh build.ps1 -Run
pwsh build.ps1 -Msix -Certificate <thumbprint>
```

The first leaves a folder in `.build\App-release` that runs on any PC with Windows 10 2004 or later: the app, `LoomGraphics.dll`, the document, and only the parts of the Swift and Visual C++ runtimes they use. The second also packs that folder into `.build\App.msix`; the certificate's subject must be the manifest's `Publisher`.

Use `build.ps1` rather than `swift run`: an app that `swift build` linked by itself has no manifest, and Windows can't find Loom's classes without one.

## Make it yours

| File | What to change |
|---|---|
| `Package.swift` | `loom`, the path to Loom, when you copy this folder elsewhere (also pass it as `build.ps1 -Loom`) |
| `Sources/App/app.loom` | The document, and its tests in `app.test.loom` |
| `Sources/App/AppWindow.swift` | The window: its title, size, backdrop, and what the document can call |
| `Windows/App.rc`, `Windows/App.ico` | The name, version and icon Windows shows |
| `Windows/AppxManifest.xml`, `Windows/Assets` | The package's identity, publisher and logos |

`build.ps1` writes Loom's classes into both manifests, so a new version of Loom needs no edit there.

Check the document without building the app:

```sh
loomc check Sources/App --trust app
loomc test Sources/App --trust app
```
