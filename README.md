# flathead-olivetin

One executable that runs [OliveTin](https://github.com/OliveTin/OliveTin) on a bare Linux host: a
[flathead](https://github.com/third-party-dev/flathead) "full" ELF file with OliveTin and its web UI
embedded. Nothing needs to be installed, and nothing needs to exist at `/var/www/olivetin`.

```sh
./flathead-olivetin-x86_64 run olivetin                      # built-in config (or the embedded olivetin_config)
./flathead-olivetin-x86_64 run olivetin -configdir /srv/ot   # your own /srv/ot/config.yaml
ln -s flathead-olivetin-x86_64 olivetin && ./olivetin ...    # same, started by name
./flathead-olivetin-x86_64 run --dry-run olivetin ...        # set everything up, print what would run
```

All arguments after `olivetin` go to OliveTin unchanged (`-configdir`, `-version`, `-syntaxcheck`,
`-startuptrace`).

## Entries

| entry | what |
|---|---|
| `olivetin_bin` | the OliveTin binary (its AGPL-3.0 license: `flathead license olivetin_bin`) |
| `olivetin_assets` | the release's `webui/` directory as a `.tar.gz` |
| `olivetin` | the script that does the work (`scripts/olivetin.sh`) |
| `olivetin_config` | optional: a default config used when no `-configdir` is given |

## What `olivetin` does

1. Unpacks `olivetin_assets` into flathead's private run directory (deleted when the run ends).
2. **No `-configdir`**: writes a config into the run directory: the embedded `olivetin_config`, or
   a minimal one (listens on `127.0.0.1:1337`, one action that pings 9.9.9.9 with busybox `ping`,
   which needs ICMP permission, e.g. root). Any `./config.yaml` or `/etc/OliveTin` is ignored.
3. **`-configdir DIR`**: edits `DIR/config.yaml` **in place**. A missing or read-only file is an error.
4. Starts OliveTin with `-configdir` pointing at the config, and stays alive to clean up.

The edit only touches the top-level `webUIDir` setting. No YAML is parsed; every other line,
comment and blank line stays byte for byte. The block it writes:

```
# BEGIN flathead-olivetin webUIDir (managed; replaced on every run)
# original: webUIDir: /var/www/olivetin        <- only if the file had its own webUIDir
webUIDir: '/run/user/1000/flathead.123.0/webui'
# END flathead-olivetin webUIDir
```

On later runs only the `webUIDir:` line inside the block changes (nothing is written when it is
already right). Limits: only a plain top-level `webUIDir:` key is recognised (not flow style, not a
second YAML document); a file without a final newline gets one; after the run the file still names
the deleted run directory, which the next run replaces (OliveTin started without flathead-olivetin
then falls back to its usual web UI locations).

Stopping: Ctrl-C, or a TERM sent to the whole process group (what a service manager does), stops
OliveTin and removes the run directory. flathead itself defers a TERM sent only to its top process
until the child exits, so use `kill -- -PGID` (or `setsid` + a group kill) rather than killing one pid.

## Building

Needs `sh`, `tar` (GNU), `gzip`, `curl` or `wget`, `sha256sum`, `od`, `awk`.

```sh
./build.sh                                   # x86_64 and aarch64 -> out/flathead-olivetin-ARCH
./build.sh x86_64
./build.sh --flathead-dir ~/flathead/build   # use your own flathead.sh + flathead-full-ARCH
./build.sh --olivetin-tarball ./OliveTin-linux-amd64.tar.gz
./build.sh --olivetin-config ./my-config.yaml   # embed olivetin_config
```

- **flathead**: `--flathead-dir`/`FLATHEAD_DIR` (a directory with `flathead.sh` and
  `flathead-full-ARCH`, e.g. a flathead checkout's `build/`). If not given, or not usable, the latest
  release of github.com/third-party-dev/flathead is downloaded into `cache/flathead/TAG/`. Those
  releases publish no checksums, so it is trusted over TLS only. `FLATHEAD_TAG` pins a tag,
  `FLATHEAD_OFFLINE=1` uses the cache.
- **OliveTin**: `--olivetin-tarball`/`OLIVETIN_TARBALL` (repeatable; the architecture is read from the
  ELF header, nothing is run). Otherwise the latest release is downloaded and checked against its
  `checksums.txt`. `OLIVETIN_TAG` pins a tag, `OLIVETIN_OFFLINE=1` uses the cache.
- `GITHUB_TOKEN` (optional) is sent to api.github.com only.
- The tags and hashes used are written to `out/flathead-inputs.txt` and `out/olivetin-inputs.txt`.

## Tests

```sh
test/test.sh                 # needs out/flathead-olivetin-$(uname -m)
SKIP_REAL=1 test/test.sh     # do not start the real OliveTin (T10, T10b, T11)
```

T1-T8 test the config editor with the shipped busybox awk, T9 the script flow in dry-run mode,
T10 starts OliveTin and fetches its web UI, T10b checks that a group TERM cleans up, T12 runs in an
image with no shell (podman or docker). aarch64 files are built but not run by the tests.

## Version and releases

The version of flathead-olivetin itself is the `VERSION` file (`X.Y.Z`); it is embedded as the data
entry `olivetin_version` (`flathead extract olivetin_version -` prints it with the OliveTin and
flathead versions used). `./bump-version.sh X.Y.Z` sets it.

`./build.sh` also writes `dist/release/`: per architecture one tar.gz holding the executable and a
`VERSIONS` file, named `flathead-olivetin-ARCH-VERSION-olivetin-OLIVETIN-flathead-FLATHEAD.tar.gz`
(for example `flathead-olivetin-x86_64-0.1.0-olivetin-3000.24.2-flathead-0.5.1.tar.gz`; a
user-supplied OliveTin archive shows as `olivetin-custom`), and `SHA256SUMS`. `EXPECT_VERSION=x.y.z ./build.sh` fails if `VERSION` differs.

GitHub Actions (`.github/workflows/build.yml`):

- a push to the branch `publish` builds, tests (x86_64) and uploads the files as a workflow artifact;
- a push of a tag starting with `v` does the same and publishes a GitHub release with the
  `.tar.gz` files and `SHA256SUMS`. The build fails unless `VERSION` equals the tag without the `v`.

```sh
./bump-version.sh 0.1.1 && ./build.sh && test/test.sh
git add -A && git commit -m "Release 0.1.1"
git tag -a v0.1.1 -m "flathead-olivetin 0.1.1" && git push origin main v0.1.1
```

Each CI build downloads the latest flathead and OliveTin releases; set `FLATHEAD_TAG` and
`OLIVETIN_TAG` in the workflow's `env` to pin them. To redo a tag: delete the GitHub release first, then
`git push origin --delete v0.1.1` and `git tag -d v0.1.1`.
