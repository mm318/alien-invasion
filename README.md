# Alien Invasion Resurrected

Standalone native and WebAssembly game written in Zig with SDL3.
Graphics and sounds are embedded in the executable.

![Alien Invasion Resurrected game screenshot](doc/screenshot.png "Alien Invasion Resurrected game screenshot")


## Usage

### Installation
```bash
git clone https://github.com/mm318/alien-invasion.git
```

### Build
All commands should be run from the newly downloaded `alien-invasion` directory.
Use Zig 0.17.1.

SDL 3.4.22 is built from the shared [SDL-zig](https://github.com/mm318/SDL-zig/tree/release-3.4.x) package,
pinned to a GitHub commit in `build.zig.zon`. The first build downloads its
sources; no system SDL installation is needed.

#### Targeting Native Desktop

To build:
```bash
zig build                  # for debug build
zig build -Doptimize=safe  # for release build
```

For convenience, to run:
```bash
zig build -Doptimize=safe run
```

#### Targeting Web Browser

First install the pinned Emscripten 7.0.5 SDK into `zig-pkg`:
```bash
zig build install-emsdk
```

To build:
```bash
zig build -Doptimize=debug -Dtarget=wasm32-emscripten   # for debug build
zig build -Doptimize=fast -Dtarget=wasm32-emscripten    # for release build (recommended)
```

For convenience, to run:
```bash
zig build -Doptimize=fast -Dtarget=wasm32-emscripten run
```

The web build is installed to `zig-out/web/index.html`.
Serve the whole `zig-out/web` directory over HTTP. The included
`coi-serviceworker.js` provides cross-origin isolation on localhost or HTTPS.


### Develop

To format the source code:
```bash
zig fmt .
```

To run the simulation and rendering regression tests:
```bash
zig build test
```

Tests live in `tests/`; rendering checks save screenshots to `zig-out/test-artifacts/`.
See [third-party notices](THIRD_PARTY_NOTICES.md) for credits and licenses.
