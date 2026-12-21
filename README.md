# Agent Boards for Mac

This development fork of [ExcalidrawZ](https://github.com/chocoford/ExcalidrawZ) adds a board directory, tabs and a native comments inspector. Live boards use the shared V2 engine. Local documents still use the embedded editor. The upstream AI features described below have been removed from this fork.

[Build script](tooling/build-agent-boards.sh) · [Bridge pin](tooling/agent-boards.lock)

A fresh Mac build needs the sibling `../excalidraw-engine` checkout with dependencies installed, Bun 1.5.0, Xcode and a signed copy of ExcalidrawZ 3.0.1 build 122 for editor assets. Set `EXCALIDRAWZ_SOURCE_APP` if the original app is outside Applications. Run `bash tooling/build-agent-boards.sh` for a local debug build.

See the [upstream project](https://github.com/chocoford/ExcalidrawZ) for the original app. This fork retains its [MIT license](LICENSE).
