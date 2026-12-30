# Alternative install locations

Goal: software is installed in advance into a shared directory (the share) and containers use it from there,
so a container starts without downloading or installing anything.

How to answer: pick one option per section by its number and letter, for example `3a, 4a, 5a, 6a, 7a`.
Section 8 takes several letters, for example `8a, 8d`. Each option lists how it would be built.

## 0. Done already

- **The share**
    - On the server: `/var/opt/setmy.info/software` (`$(smi-var-location)/software`), made by the RPM and deb
      packages.
    - In a container: mounted at `/opt/setmy.info/alternative` (`smi-alternative-location`, override
      `SMI_ALTERNATIVE_DIR`).
    - Inside it, `opt/` mirrors `/opt`: `<share>/opt/maven`, `<share>/opt/jdk`.
- **Using the share in a container**
    - `smi-alternative-activate` links every entry of `<share>/opt` into `/opt`, so `/opt/maven` points into the
      share and the existing profiles work unchanged.
    - `smi-docker-command` and `smi-container-run` run it as root at container start, before root is dropped.
    - `smi-k8s-job-apply` and `smi-k8s-download` mount the share read-only (`SMI_K8S_ALTERNATIVE_PATH`).
- **Packages moved under `/opt`** so the share can serve them
    - `kubectl`, `minikube`, `vscode` from release files with a SHA-256 check.
    - `hf`, `opentofu`, `awscli`, `antigravity`, `codex` with their installer's own target option.
- **Putting software into the share (3a, 6a)**
    - `SMI_OPT_DIR=$(smi-var-location)/software/opt smi-install-package mvn cmake gradle`.
    - 63 archive packages can do it; `smi-install-package(1)` lists them.

## 1. How a container uses the share — decided: 1a

- **a. Link the share into `/opt` at start (done)**
    - `smi-alternative-activate` makes `/opt/NAME` a link to `<share>/opt/NAME` for every entry.
    - A real directory already in `/opt` (unpacked by the image) is reported and kept, the image wins there.
    - Needs root for a moment at start, which `smi-docker-command` and `smi-container-run` already have.
- **b. One prefix variable**
    - New `SMI_OPT_DIR` (default `/opt`), used by all 115 profiles and 82 package files that name `/opt`.
    - A container sets `SMI_OPT_DIR=/opt/setmy.info/alternative/opt`; no links, no root needed.
    - All software then comes from the share; mixing share and image per tool is not possible.
- **c. A search list of prefixes**
    - New `SMI_OPT_PATH`, for example `/opt/setmy.info/alternative/opt /opt`; a profile takes the first
      directory that has the tool.
    - Mixes per tool and needs no root; the same 197 files change as in b, plus a lookup function.
- **d. The share brings its own profiles**
    - The share has a `profiles/` directory that `loadProfiles` searches before the toolset's own.
    - Only one file changes here; the share must ship a correct profile for each tool.
- **e. Mount single directories only**
    - The container mounts `<share>/opt/jdk` directly over `/opt/jdk`, nothing in the toolset changes.
    - Fine for one or two tools; every deployment file must list them.

## 2. Where the share lives — decided: 2a

- **a. `/opt/setmy.info/alternative` in the container, `/var/opt/setmy.info/software` on the server (done)**
    - Follows FHS: `/opt/<provider>` for the mount, `/var/opt/<provider>` for the data.
    - `SMI_ALTERNATIVE_DIR` and `SMI_K8S_ALTERNATIVE_PATH` change them.
- **b. `/mnt/software`**
    - Shorter, but outside the toolset's directories; `/mnt` is meant for temporary mounts.

## 3. How software is put into the share — decided: 3a, done

- **a. `smi-install-package` takes a target directory (done)**
    - `SMI_OPT_DIR` (default `/opt`) is the directory, `SMI_SUDO` (default `sudo`, empty means no sudo) the
      command for root.
    - Use: `SMI_OPT_DIR=$(smi-var-location)/software/opt smi-install-package mvn cmake gradle`.
    - Every package of the command is checked first; if one cannot go there, nothing is installed, exit 1.
    - Also exit 1: a relative directory, or one that is not writable with `SMI_SUDO` empty.
    - Without `SMI_OPT_DIR` installs are as before, into `/opt` with sudo.
- **b. A new command `smi-alternative-install PACKAGE ...`** — not chosen
    - Would only set `SMI_OPT_DIR` to the share and call `smi-install-package`.
- **c. Stay by hand** — not chosen
- **d. Fill the share from inside a container, as a Kubernetes job** — not chosen

## 4. Which packages can go into the share — decided: the archive packages

This section was only about which package files are changed in the code, not about installing anything.
What goes into a share, and when, is decided on the machine that fills it.

- **Changed: every package unpacked from an archive or copied as a binary (63)**
    - Their install step uses `${SMI_SUDO}` and `${SMI_OPT_DIR}` instead of `sudo` and `/opt`.
    - For example `mvn`, `cmake`, `gradle`, `jdk*`, `node`, `go`, `groovy`, `ninja`, `kubectl`.
- **Unchanged, `/opt` only**
    - Built from source: `python*`, `erlang`, `elixir`, `freenginx`, see section 5.
    - Run by a vendor installer: `awscli`, `codex`, `hf`, `opentofu`, `antigravity`, `clojure`, `lein`, `sbcl`,
      `vllm`.
    - Writing host files: `camundam` (desktop file), `forgejo` (systemd unit).
    - Not under `/opt` at all: section 8.

## 5. Software built from source (`python*`, `erlang`, `elixir`) — open, a proposal

The build writes its install path into the program (`./configure --prefix`), so a build is only right for
the path it was built for. In a container the share is used as `/opt/NAME` through the links of 1a.

- **a. Build for `/opt`, install into the share with `DESTDIR` (recommended)**
    - `smi-build-package` stays as it is: `--prefix=/opt/python-3.14.x`, the path a container sees after
      `smi-alternative-activate`.
    - The install step with `SMI_OPT_DIR` runs `make install DESTDIR=<staging>` and moves
      `<staging>/opt/*` into `SMI_OPT_DIR`, links relative; Python, Erlang and freenginx support `DESTDIR`.
    - Elixir is copied, not installed by `make`, so its install step only needs `SMI_OPT_DIR` like an archive.
    - Use: `smi-build-package erlang`, then `SMI_OPT_DIR=... smi-install-package erlang`.
- **b. Build for the share's own path**
    - `--prefix=/opt/setmy.info/alternative/opt/python-3.14.x`, the path where containers mount the share.
    - The build host must mount the share at that same path, and a container works only with the share at
      the default mount point.
- **c. Build inside a container job**
    - The job mounts the share writable at the serving path and runs build and install there (3d).

Elixir needs Erlang while it is built. With 5a, Erlang must be at `/opt/erlang-VERSION` on the build host:

- **d. Activate the share on the build host (recommended with 5a)**
    - After Erlang is in the share: `sudo SMI_ALTERNATIVE_DIR=$(smi-var-location)/software smi-alternative-activate`.
    - `/opt/erlang` and `/opt/erlang-VERSION` then point into the share; `smi-build-package elixir` finds `erl`.
    - The build host runs the same software as the containers.
- **e. Install Erlang also normally into `/opt` of the build host**
    - `smi-install-package erlang` without `SMI_OPT_DIR`, beside the share; two copies to keep at one version.
- **f. A setting for the build: `SMI_BUILD_OPT_DIR`**
    - The Elixir build puts `${SMI_BUILD_OPT_DIR}/erlang/bin` first on the PATH; Erlang's own scripts still
      name `/opt/erlang-VERSION`, so this works only together with d or e.

## 6. Links inside the share — decided: 6a, done

- **a. `makeOptLink` always makes relative links (done)**
    - `maven -> apache-maven-3.10.3`, the same in `/opt` and in the share.
    - A link between different directories, such as the Python series link, stays absolute.
- **b. Relative only when installing into the share** — not chosen
- **c. Keep absolute links** — not chosen

## 7. Owner and permissions in the share — skipped for now

Archives keep the user ids they were packed with (for example `1001:1001`). Not handled by the install; when
it matters, `chown -R root:root` and `chmod -R go+rX` the share after filling it.

- **a. The install sets owner `root:root` and `go+rX`** — not built
- **b. Only `go+rX`** — not built
- **c. Leave as unpacked** — today

## 8. Packages that do not install under `/opt` — open, choose any

These cannot be served by the share until they install under `/opt`.

- **a. Run the vendor installer with a different `HOME`**: `claude`, `cursor`, `qwen`
    - The installer writes into `~/.local` of a staging directory; the install copies it to `/opt/NAME-VERSION`.
    - Their self-update must be switched off in the profile, or they put a copy back into the user's home.
- **b. npm with its own directory**: `codewhale`
    - `npm install -g --prefix /opt/codewhale-VERSION codewhale@VERSION`, instead of inside the `node`
      directory.
- **c. Release files instead of system packages**: selenium drivers, docker CLI, `neo4j`, `opensearch`,
  `opensearch-dashboard`
    - Unpack the vendor's tarball or binary to `/opt/NAME-VERSION`, as already done for `kubectl`.
- **d. One Python venv per tool under `/opt`**: `dvc`, `jupyter`, the `mcp` command
    - `/opt/NAME-VERSION/venv`, the command linked to `/opt/NAME-VERSION/bin`.
- **e. Jars under `/opt`, linked from the SMI lib directory**: `derby`, `h2`, `pgjdbc`, `sqlitejdbc`,
  `greenmail`, `jenkins`, `jpm`, the selenium jar
    - `/opt/h2-VERSION/h2.jar`, and `$(smi-lib-location)/jdbc/h2.jar` a link to `/opt/h2/h2.jar`.
- **f. Downloaded Python wheels in the share**: `pytorch`, `scikit`, `tensorflow`, `tinker`
    - These stay in each project's venv, but `pip` installs them from `/opt/wheels-...` instead of the network.
- **g. Unpack the RPM instead of installing it**: `libreoffice`
    - `rpm2cpio | cpio` and keep only its `/opt` part.
- **h. Services stay out of the share**: docker daemon, `k3s`, `nginx`, and the services of `neo4j`,
  `opensearch`, `forgejo`
    - They need users, units and ports on a host; no change.

## 9. A list of what the share holds — decided: 9c, nothing for now

- **a. A manifest file written by every install into the share**
    - `<share>/manifest` with package, version, date per line.
    - `smi-alternative-list` prints it, so "which Java is in this pod" is one command.
- **b. No file, only a command that looks**
    - `smi-alternative-list` runs `--version` of what it finds in `<share>/opt`.
- **c. Nothing for now**

## 10. Base images — decided: 10b, keep them

The images `setmy-info-rocky-java` and `-node` unpack their own JDK and Node into `/opt`; those real
directories are kept over the share (1a), so the share cannot replace them.

- **a. Remove them from the images (in `setmy-info-docker`)**
    - Smaller images, faster pulls; the JDK and Node always come from the share.
    - Containers without the share then have no JDK or Node.
- **b. Keep them**
    - Images work alone; the share serves only what the image does not have.

## 11. Filling and trying a share

- **Fill**
    - `smi-download-package mvn cmake gradle`
    - `SMI_OPT_DIR=/var/opt/setmy.info/software/opt smi-install-package mvn cmake gradle`, through sudo as before, or
      `SMI_OPT_DIR=$HOME/software/opt SMI_SUDO= smi-install-package mvn cmake gradle` as a user.
- **Try without a container and without touching `/opt`**
    - `mkdir -p $HOME/opt-test`, then
      `SMI_ALTERNATIVE_DIR=$HOME/software SMI_ALTERNATIVE_OPT_TARGET=$HOME/opt-test smi-alternative-activate`.
    - `$HOME/opt-test/maven/bin/mvn -v`.

