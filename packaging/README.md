# Packaging

Everything needed to ship Diffuse as a `.deb`, an `.rpm`, an Arch package or a
one-line installer. CI builds and publishes all of these from
[`.github/workflows/release.yml`](../.github/workflows/release.yml) on every
`v*` tag.

## Layout

| Path | What it is |
| --- | --- |
| `nfpm.yaml` | Single manifest used for both `.deb` and `.rpm` |
| `systemd/diffuse.service` | Unit installed by the packages (`/usr/bin/diffuse`) |
| `install-latest.sh` | Downloads + verifies + installs the latest release |
| `aur/diffuse-linux/PKGBUILD` | AUR package tracking releases |
| `aur/diffuse-linux-git/PKGBUILD` | AUR package tracking `main` |

The source install unit at `contrib/diffuse.service` remains for
`~/.local` installs and points at `%h/.local/bin/diffuse`.

## Dependency matrix

Diffuse itself has no compiled code, so all packages are `all` / `noarch`.
Only Quickshell is load-bearing.

| Dependency | Arch | Fedora | Debian/Ubuntu |
| --- | --- | --- | --- |
| Quickshell | `quickshell` | COPR (see quickshell.org) | build from source |
| Lyrics | `python` (stdlib) | `python3` | `python3` |
| Beats | `python-numpy`, `pulseaudio-utils` | `python3-numpy`, `pulseaudio-utils` | `python3-numpy`, `pulseaudio-utils` |
| Shader rebuilds | `qt6-shadertools` | `qt6-qttools-devel` (qsb) | `qttools6-dev` / `qt6-shadertools` |

`.deb` / `.rpm` list Quickshell as a **weak** dependency (Recommends) so the
package installs on distros that do not ship it; install it yourself first.

## Building locally

Install [nfpm](https://nfpm.goreleaser.com) v2, then:

```bash
VERSION=1.4.1 ARCH=all    nfpm package -f packaging/nfpm.yaml -p deb
VERSION=1.4.1 ARCH=noarch nfpm package -f packaging/nfpm.yaml -p rpm
```

The package name is `diffuse-linux`, the binary is `diffuse`, and the shell
lands in `/usr/share/diffuse/shell`. `bin/diffuse` resolves that path through
`$here/../share/diffuse/shell`, so `/usr/bin/diffuse` works unmodified.

The tarball attached to releases is produced with:

```bash
git archive --prefix=diffuse-linux/ -o diffuse-linux.tar.gz HEAD
```

`install-latest.sh` expects exactly that prefix (`--strip-components=1`).

## Arch / AUR

Each AUR package must live in its own directory when pushed. From a clean
AUR clone, copy the matching directory's `PKGBUILD` in, then:

```bash
updpkgsums
makepkg --printsrcinfo > .SRCINFO
makepkg -si
```

Bump `pkgver` and the tag checksum in `diffuse-linux/PKGBUILD` for each
release. `diffuse-linux-git` computes its own `pkgver` from the commit count.

## Publishing a release

```bash
git tag -a v1.4.2 -m "Diffuse 1.4.2"
git push origin v1.4.2
```

The workflow builds the tarball, `.deb`, `.rpm`, `checksums.txt`, and attaches
them to a GitHub release. `workflow_dispatch` runs the same build and uploads
the artifacts without creating a release, which is useful for testing the
packaging before a tag.
