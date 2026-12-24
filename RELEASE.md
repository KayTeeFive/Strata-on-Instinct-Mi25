# Building a gfx900 release archive

The result is an unofficial engine package in the layout of the upstream Strata packages:

```text
release/strata-engine-<version>-linux-x86_64-hip-gfx900.tar.gz
release/strata-engine-<version>-linux-x86_64-hip-gfx900.tar.gz.sha256
release/strata-engine-<version>-linux-x86_64-hip-gfx900.tar.gz.entry.json
```

## Requirements

- Linux x86_64 with Docker and Git. No GPU is needed to build
- This repository
- Internet access: the script installs `patchelf` in the build container

## Steps

1. Build and pack (the image and sources are prepared automatically):

   ```sh
   ./make_release900.sh
   ```

2. Check the checksum:

   ```sh
   cd release && sha256sum -c *.tar.gz.sha256
   ```

`JOBS=8` sets the number of compile jobs (default 4). `CLEAN=1` rebuilds from scratch. `SKIP_BUILD=1` repacks the existing `src/build-900-release`.

## What the script does

It calls `run_build900.sh` with `RELEASE=1`, which compiles `src/build-900-release` through `build900.sh` (`STRATA_PORTABLE=ON`, tests off). Then it collects the files, writes the manifest, verifies it with upstream `ec.verify` and packs it with upstream `feed_tool.pack_engine`.

| Path in the archive | Content |
| --- | --- |
| `strata` | Engine binary |
| `*.so.*` | ROCm and other libraries from the build image |
| `rocblas/library/` | rocBLAS kernels for `gfx900` |
| `licenses/`, `LICENSE*` | License notices |
| `BUILD.json` | Version, source commit, architecture |
| `engine-component.json` | SHA-256 and size of every file |

## Differences from an upstream package

No picture readers, no signature (`strata update` and the app will not install it), and the libraries come from Debian forky.

## Before publishing

- Install the archive as described in [Install.md](Install.md) and run a model on a real card. Check the answers.
- Review `licenses/` and any `no license notice` warnings of the script.
- Commit the patch that matches the source commit in `BUILD.json`, so the binary can be rebuilt.
- Note that `debian:forky` changes over time: two builds of the same commit are not byte-identical.