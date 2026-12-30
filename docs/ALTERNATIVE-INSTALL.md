# Alternative install locations

Decision document. It describes what the toolset can do today, what the container use case needs, and the
solutions that can deliver it. Pick a solution and its options in [section 9](#9-decision-sheet), and the
implementation follows from that.

**Decided and implemented (2026-12-23): solution B with B1, B3 and B7**, the unmarked options taking their first
value: P1 `/opt/setmy.info/alternative` with an `opt/` level inside it, `SMI_ALTERNATIVE_DIR` as the override.
The commands are `smi-alternative-location` and `smi-alternative-activate`, and `smi-docker-command` runs the
latter as root before the image's root script. The install side F, the manifest G and the thinning of the base
images are not done; the share is prepared by hand or by F later. How to use what is done, and how to fill the
share by hand, is in [section 11](#11-using-it-today).

**Added (2026-12-26): `smi-container-run [-u USER] [-r ROOT_SCRIPT] COMMAND ...`**, the runner that needs no sudo.
Started as root it runs `smi-alternative-activate` and the root script, deletes sudo, and drops to `USER` with
`setpriv` (no capabilities, empty bounding set, no new privileges, umask 002). The base image stays root by
default and no image has to pick a user or carry a sudoers entry for it. The Kubernetes jobs use it with
`smi-k8s-job-apply -p USER`; without `-p` a job runs its command directly. `smi-docker-command` stays for images
whose user has a sudoers entry.

## 1. Purpose

Software must be installed and upgraded **in advance**, outside the container, on a host directory that is
exported over NFS, and then **served into** a Docker container or a Kubernetes pod as a directory that is first
on the `PATH`. A container must then start without downloading or installing anything, so that its start is as
fast as the image pull allows.

The alternative is needed for `.package` and `.profile`. It is **not** needed for the `smi` package itself: the
toolset is built into the base image, `/opt/setmy.info` exists in every environment, and
`/etc/profile.d/setmy-info.sh` is already active there.

The container may still run one script as root at start, through `smi-docker-command`, before sudo is taken
away and the restricted user takes over. That root window stays; what must leave it is the package install.

## 2. What exists today

### 2.1 Download and install

| File                                          | What it does                                        |
|-----------------------------------------------|-----------------------------------------------------|
| `src/main/sh/bin/smi-download-package`        | `createHomePackagesFolder`, `downloadPackages ${*}` |
| `src/main/sh/bin/smi-build-package`           | `buildPackages ${*}`                                |
| `src/main/sh/bin/smi-install-package`         | `installPackages ${*}`                              |
| `src/main/sh/packages/lib/packages.sh`        | the whole mechanism, 85 lines                       |
| `src/main/sh/packages/lib/packages/*.package` | 108 package definitions                             |

`packages.sh` has exactly two configurable locations, both at the top of the file:

```sh
SYSTEM_PACKAGES_DIR=$(smi-packages-location)      # /opt/setmy.info/lib/packages, the definitions
HOME_PACKAGES_DIR=$(smi-home-packages-location)   # ~/.setmy.info/packages, the downloaded archives
```

`smi-home-packages-location` honours `SMI_HOME_PACKAGES_DIR`, and `smi-home-location` honours `SMI_HOME_DIR`,
so the **download** directory is already relocatable. `includePackage` reads the system definition and then the
home definition, both, home last, so a `.package` file can already be **overridden per user**.

### 2.2 Where a package installs

The install target is written literally in each `.package` file. `jdk21.package` is the shape of most of them:

```sh
jdk21_install_func() {
    sudo tar --overwrite -xvzf ${HOME_PACKAGES_DIR}/${JDK21_TAR_GZ_FILE_NAME} -C /opt
    makeOptLink /opt/jdk21 /opt/${JDK21_DIR_NAME}
}
```

Counted over the 108 definitions:

- 71 files name `/opt`, 262 occurrences in all
- 42 unpack with `-C /opt`
- 92 use `sudo`
- 37 never touch `/opt`: 9 install with `dnf` (`docker`, `dvc`, `kubectl`, `libreoffice`, `neo4j`, `nginx`,
  `opensearch`, `opensearch-dashboard`, `vscode`), others install into `~/.local`, into a project `.venv`, or
  into the SMI lib directory as a jar. **None of these 37 can be served from a share**; they are out of scope.

`makeOptLink` (`src/main/sh/packages/lib/packages.sh:74`) is the single shared place that creates the
`/opt/<name>` links, and it is the single shared place that would need the prefix and the privilege switch.

A package built from source bakes its prefix into the result. `python314.package` configures with
`--prefix=/opt/python-3.14.11`, so that build **cannot be moved** to another prefix afterwards; it has to be
configured for the prefix it will be used from. The same holds for `erlang`, `elixir` and `smi`. A tarball
release — every JDK, `node`, `maven`, `gradle`, `groovy`, `go`, `cmake`, `ninja` — is relocatable and is the
easy part.

### 2.3 Profiles

| File                                                    | What it does             |
|---------------------------------------------------------|--------------------------|
| `src/main/sh/lib/profiles.sh`                           | `loadProfiles`, 24 lines |
| `src/main/sh/term/lib/profiles/*.profile`               | 109 profiles             |
| `src/main/sh/bin/term`, `term-activate`, `term-profile` | load, activate, edit     |

`loadProfiles` resolves each name against `${HOME}/.term/<name>.profile` first and
`$(smi-lib-location)/profiles/<name>.profile` second, and recurses into `PROFILES` after sourcing, which is how
`latest.profile` composes its list. A profile is two or three lines:

```sh
export JAVA_HOME=/opt/jdk-21.0.2
export PATH=${JAVA_HOME}/bin:${PATH}
```

104 of the 109 profiles name `/opt`. The five that do not are `latest`, `projectx` (lists only), `greenmail`
(the SMI lib directory) and `claude`, `antigravity` (`~/.local/bin`, with the idempotent `case ":${PATH}:"`
guard that is worth copying wherever `PATH` is extended).

### 2.4 The container start flow

`setmy-info-docker` builds `setmy-info-rocky` with the SMI RPM in it, and `setmy-info-rocky-java`,
`-node`, `-python`, `-elixir` on top, each unpacking one tarball into `/opt` in a build stage and setting
`ENV JAVA_HOME=/opt/jdk`, `ENV PATH=...`. The image carries the software.

`setmy-info-rocky-java-ci` is the one that installs at start:

```sh
# setmy-info-rocky-java-ci/src/main/sh/do-install-node, run as root by smi-docker-command
SMI_PACKAGES="mvn gradle cmake dvc go julia node lein groovy"
smi-download-package ${SMI_PACKAGES}
smi-install-package ${SMI_PACKAGES}
```

This is the slow start the alternative has to replace. The file still carries the commented-out earlier attempt,
an `smi-sync` from a shared packages directory into `~/.setmy.info/packages`, which cut the download but not the
install.

The root window is `src/main/sh/docker/bin/smi-docker-command` plus `smi-docker-root-once`: `sudo` runs the root
script with `/etc/profile.d/setmy-info.sh` sourced, then `rm -f /etc/sudoers` and `rm -f /usr/bin/sudo`, then
the restricted script runs as the container user. Two consequences for everything below:

- **sudo rebuilds the environment**, which is why `smi-docker-command` re-sources the profile script. A variable
  that the root phase must see belongs in `/etc/profile.d/setmy-info.sh`, in the image `ENV`, or on the command
  line — not in the shell that calls `sudo`.
- After the root phase there is **no way back to root**. Anything that needs root must happen in that one
  script, and nothing after it may need write access to `/opt`.

### 2.5 Prior art for shares in the toolset

- `smi-var-location` → `/var/opt/setmy.info` on Linux
- `smi-gintra-location` → `/var/opt/setmy.info/gintra`, `smi-gintra-mount-location` → `/mnt/gintra`
- `smi-packages-shared-location` → the per-organization archive cache, with `SMI_SHARED_PACKAGES_DIR` to
  override it
- `src/main/resources/cmake/sh/base/targets.cmake:18` and `.../base/lib.cmake:5` install an **empty**
  `source-modules` directory, the precedent for shipping an empty mount point

### 2.6 Summary of the gap

"Alternative location" today means **where archives are downloaded** and **which definition file is read**. It
does not mean where software is installed, and it does not mean where a profile looks for it. Both of those are
literal `/opt` in 175 files.

## 3. Requirements

1. Container start installs nothing and needs no download. Start cost is the mount plus the profile load.
2. Software is prepared and upgraded in advance, on the host or on the NFS server, using the version pins of
   this project, so that `.package` files stay the single source of truth for versions.
3. The alternative directories come **first** on `PATH`, before anything the image carries.
4. No root inside the runtime container for the alternative itself. The root window may be used for setup that
   costs milliseconds, but must not be needed for installing software.
5. `/opt/setmy.info` itself is never alternative. It comes with the image.
6. Changes in `setmy-info-scripts` are preferred over changes in `setmy-info-docker`.
7. POSIX `/bin/sh`, FHS 3.0 for the paths, KISS and YAGNI, each change documented in a man page and in the
   changelog.

## 4. The decisions behind every solution

- **D1 Mount path in the container.** Where the share appears. See the options in 4.1.
- **D2 Who redirects.** The profile (`PATH` points elsewhere), or `/opt` itself (links point elsewhere).
- **D3 Granularity.** Everything from the share, or a named list of packages, or whatever the share happens to
  hold.
- **D4 The preparing side.** Who builds the tree and at which path, which decides whether source-built software
  can be served at all.

### 4.1 Mount path and FHS 3.0

FHS 3.0 reserves the top level of `/opt` for provider names, so `/opt/alternative` is not available to us;
`setmy.info` is our name and everything of ours belongs under it. The candidates:

| Option | Path in the container         | Note                                                                                                                                               |
|--------|-------------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------|
| **P1** | `/opt/setmy.info/alternative` | Inside the SMI tree, found with `$(smi-location)/alternative`. The RPM ships the empty directory as the mount point, as it ships `source-modules`. |
| **P2** | `/opt/setmy.info/software`    | The same, named after the export, `/var/opt/setmy.info/software`.                                                                                  |
| **P3** | `/mnt/software`               | Matches `/mnt/gintra`. FHS 3.0 §3.11 keeps `/mnt` for temporary mounts, so it is the weakest of the three for a permanent one.                     |

On the **server** side, `/var/opt/setmy.info/software` is FHS 3.0 §5.5 correct — variable data of an `/opt`
package — and it matches `/var/opt/setmy.info/gintra`. `/srv/setmy.info/software` (§3.17, data served by this
system) is equally defensible and reads better for a dedicated file server.

Inside the mount, keeping an `opt/` level, so that the JDK is at `<mount>/opt/jdk`, makes the tree a mirror of
`/opt`, leaves room for `<mount>/etc` and `<mount>/var` later, and is what lets solution B link entries
straight across. The user's sketch, `NFS_SERVER:/var/opt/setmy.info/software/opt/jdk` served as
`/opt/setmy.info/alternative/opt/jdk`, is P1 with that level.

The real server name, export options and mount units belong in the deployment configuration, never in this
repository.

## 5. Solutions

Solutions A to E answer "how does the container find the software" and are alternatives to each other. F
answers "how is the tree prepared" and is needed by all of them except A; G is optional on top of any.

### A. Mount only, no change in the toolset

Mount each directory where the image already expects it: the share's `jdk` over `/opt/jdk`, its `node` over
`/opt/node`. Docker `-v`, or a Kubernetes `volumeMounts` entry per tool. `ENV JAVA_HOME=/opt/jdk` in the
existing images then already points at the share.

- **Changes:** none in `setmy-info-scripts`. One mount per tool in compose files and pod specs.
- **Start cost:** none.
- **Root needed:** none.
- **For:** nothing to implement, nothing to maintain, works today.
- **Against:** the list of tools lives in every deployment file instead of in the toolset; a tool added to the
  share needs a new mount everywhere; mounting over `/opt/jdk` hides the image's own copy rather than ordering
  the two; nothing outside containers benefits. It fails requirement 6.
- **Verdict:** the baseline to measure against, and a sound fallback for one or two tools. Not an answer for
  "java and maven and node and groovy and go, and more later".

### B. Link the share into `/opt` in the root window

One mount, at the path of D1. In the root phase, a new command walks the share and links each entry into
`/opt`:

```sh
# smi-alternative-activate, run as root by smi-docker-command, before sudo goes away
ALTERNATIVE_OPT_DIR=$(smi-alternative-location)/opt
for ALTERNATIVE_ENTRY in ${ALTERNATIVE_OPT_DIR}/*; do
    [ -e "${ALTERNATIVE_ENTRY}" ] || continue
    ln -sfn "${ALTERNATIVE_ENTRY}" /opt/$(basename "${ALTERNATIVE_ENTRY}")
done
```

`/opt/jdk` then points into the share, and every profile, every `ENV JAVA_HOME=/opt/jdk` and every script that
ever wrote `/opt/jdk` keeps working unchanged.

- **New:** `smi-alternative-location` (the mount path, with an override variable), `smi-alternative-activate`,
  two man pages, the empty mount point in cmake.
- **Changed:** nothing. Not one of the 104 profiles, not one of the 71 package files.
- **Start cost:** one `ln` per entry, milliseconds.
- **Root needed:** yes, once, in the window that already exists.
- **For:** by far the smallest change for the largest effect; `makeOptLink` already does exactly this, so the
  idea is in the project's grain; works for anything that reads `/opt`, not only for profiles.
- **Against:** needs a writable `/opt`, so it is out for a read-only root filesystem and for a pod that runs as
  non-root from PID 1; a real directory left in the image, `/opt/jdk-26.0.2.1` from `setmy-info-rocky-java`,
  blocks the link and has to be reported or removed, which in the end means thinning those images; the links
  are invisible in the deployment files, so a surprise is harder to trace.
- **Options:**
    - **B1** Link every entry of the share, or **B2** link only the names in `SMI_ALTERNATIVE_PACKAGES`.
    - **B3** A real directory in the way is reported and skipped, or **B4** removed, or **B5** it stops the
      command with a non-zero status.
    - **B6** The command is called by the image's own root script, or **B7** `smi-docker-command` calls it itself
      before the root script, so every container gets it for free.

### C. One prefix variable in profiles and packages

`SMI_OPT_DIR` (default `/opt`) is read by every profile and every package definition:

```sh
export JAVA_HOME=${SMI_OPT_DIR}/jdk-21.0.2       # profile
sudo tar -xvzf ... -C ${SMI_OPT_DIR}             # package
```

The default is exported from `/etc/profile.d/setmy-info.sh`, beside `SMI_PROVIDER` and `SETMY_INFO_PATH`, so
that it survives `sudo` and is set for every shell. A container that wants the share sets it in its `ENV` or in
its pod spec.

- **New:** the variable, its default in the profile script, `smi-opt-location` to print it.
- **Changed:** 104 profiles and 71 package files, mechanically.
- **Start cost:** none.
- **Root needed:** none.
- **For:** one concept, one variable, no search logic, no links, works identically inside and outside
  containers; the install side comes almost free with F.
- **Against:** all or nothing. The whole of `/opt` moves together, so java from the share and node from the
  image is not expressible. Every path in the share must also exist in it — the share has to be complete. And
  it is a 175-file sweep.
- **Options:**
    - **C1** `SMI_OPT_DIR`, **C2** `SMI_ALTERNATIVE_DIR`, or **C3** `SMI_SOFTWARE_DIR` as the name.
    - **C4** Profiles write the bare `${SMI_OPT_DIR}` and rely on the default being exported, or **C5** they write
      `${SMI_OPT_DIR:-/opt}` and stand alone when sourced by hand.

### D. A prefix search list

`SMI_OPT_PATH` holds more than one prefix, tried in order, defaulting to `/opt` alone. A shell function
resolves a name against it:

```sh
# in profiles.sh, in scope for every profile loadProfiles sources
optDir() {
    for OPT_PREFIX in ${SMI_OPT_PATH:-/opt}; do
        if [ -e "${OPT_PREFIX}/${1}" ]; then echo "${OPT_PREFIX}/${1}"; return 0; fi
    done
    echo "/opt/${1}"
}
```

```sh
export JAVA_HOME=$(optDir jdk-21.0.2)            # profile
```

With `SMI_OPT_PATH="/opt/setmy.info/alternative/opt /opt"` the share wins where it has the directory and the
image wins everywhere else, per tool, with no list to maintain anywhere: what the share holds, the share serves.

- **New:** `optDir` in `profiles.sh` and in `packages.sh`, the variable, its default and documentation.
- **Changed:** 104 profiles, and 71 package files if the install side follows.
- **Start cost:** one `test -e` per profile entry. Nothing.
- **Root needed:** none.
- **For:** answers requirement 3 exactly, mixes share and image per tool, degrades to today's behaviour when
  the share is missing, so one image serves both the prepared and the self-contained case.
- **Against:** the same 175-file sweep as C, plus a function that profiles depend on, so a profile sourced
  outside `loadProfiles` needs the function sourced too; "whichever exists wins" is implicit and will surprise
  somebody once.
- **Options:**
    - **D1** A space-separated list, easy in POSIX `for`, or **D2** colon-separated, which reads like `PATH` and
      needs an `IFS` dance.
    - **D3** The function lives in `profiles.sh`, or **D4** in a small `opt.sh` library that `profiles.sh`,
      `packages.sh` and a stand-alone profile can all source.
    - **D5** A name found nowhere falls back to `/opt/<name>` as above, or **D6** resolves to empty so the profile
      can skip the `PATH` entry entirely.

### E. The share brings its own profiles

`loadProfiles` searches one more directory, the share's own `profiles`, so that whoever prepares the tree also
ships the profiles that describe it, written against its paths. The 104 system profiles are never touched.

```
${HOME}/.term/<name>.profile                           # the user's own, unchanged, still strongest
$(smi-alternative-location)/profiles/<name>.profile     # new
$(smi-lib-location)/profiles/<name>.profile             # the image's own
```

A generator, `smi-alternative-profiles-generate`, writes the share's profiles from the system ones by rewriting
the prefix, so they are derived and not hand-kept.

- **New:** one directory in the search of `profiles.sh`, `smi-alternative-location`, the generator, man pages.
- **Changed:** `src/main/sh/lib/profiles.sh`, about four lines. No profile, no package definition.
- **Start cost:** one more `test -f` per profile.
- **Root needed:** none.
- **For:** the share becomes self-describing, which is the honest model — it was prepared elsewhere, so it
  should say where its software is; follows the project's bottom-up rule, the toolset knowing nothing about any
  particular share; tiny change in this repository.
- **Against:** profiles are duplicated into the share and can drift from the toolset, which the generator
  reduces but does not remove; only profiles are redirected, so a script with `/opt/jdk` in it still finds the
  image's copy.
- **Options:**
    - **E1** Home, share, system, as above, or **E2** share, home, system, if the share must win over a user's
      own edit.
    - **E3** The generator rewrites the system profiles, or **E4** the share holds hand-written profiles only, or **E5**
      both: generate, then let a hand-written file in the share override.

### F. The install side: prefix and privilege in `packages.sh`

Needed by B, C, D and E alike, because all four assume somebody already filled the share. Two variables at the
top of `packages.sh`, used by `makeOptLink` and by the package definitions:

```sh
SMI_OPT_DIR=${SMI_OPT_DIR:-/opt}
SMI_SUDO=${SMI_SUDO-sudo}        # SMI_SUDO= (empty) installs without sudo
```

```sh
jdk21_install_func() {
    ${SMI_SUDO} tar --overwrite -xvzf ${HOME_PACKAGES_DIR}/${JDK21_TAR_GZ_FILE_NAME} -C ${SMI_OPT_DIR}
    makeOptLink ${SMI_OPT_DIR}/jdk21 ${SMI_OPT_DIR}/${JDK21_DIR_NAME}
}
```

The tree is then prepared by an ordinary user, on the NFS server or on any host that mounts it writable:

```sh
SMI_OPT_DIR=/var/opt/setmy.info/software/opt SMI_SUDO= smi-download-package jdk21 mvn node
SMI_OPT_DIR=/var/opt/setmy.info/software/opt SMI_SUDO= smi-install-package  jdk21 mvn node
```

One source of truth for versions, no root anywhere, and an upgrade is the same two commands.

- **Changed:** up to 71 package definitions and `makeOptLink`.
- **For:** makes "prepared in advance" a first-class mode of the toolset rather than a thing done by hand with
  `tar`; removes `sudo` from the path entirely for a writable target; the download side already works this way
  through `SMI_HOME_PACKAGES_DIR`.
- **Against:** the largest sweep in this document; `SMI_SUDO=` empty is a footgun on a target that is not
  writable, where the failure is a confusing permission error rather than a clear message.
- **The prefix trap.** A source-built package bakes its prefix in, so `python314` prepared under
  `/var/opt/setmy.info/software/opt` and served as `/opt/setmy.info/alternative/opt` is broken. Three ways out,
  and this is the real content of decision D4:
    - **F1** Prepare the tree at **the same path it is served at**: bind-mount or export the share so that the
      preparing machine also sees `/opt/setmy.info/alternative`. Everything then works, source builds included.
    - **F2** Serve only relocatable software — JDKs, `node`, `maven`, `gradle`, `groovy`, `go`, `cmake`, `ninja` —
      and leave the source-built `python`, `erlang`, `elixir` in the image. Smallest scope, covers the stated use
      case of java and node.
    - **F3** Prepare the tree from **inside a container** built on the same image, which mounts the share at the
      serving path and still has root: the same `.package` files, the same paths, a `smi-install-package` run as a
      Kubernetes job: `smi-k8s-job-apply -r ROOT_SCRIPT` runs a root script of the image through
      `smi-docker-command` before the root drop. Its job pods mount the share read-only at the serving path, so a
      prepare job needs a job YAML file of its own that mounts it writable. One image, two roles.
- **Options:**
    - **F4** Sweep all 71 files at once, or **F5** a first wave of the tools that are actually shared — the
      `latest` set of JDKs, maven, gradle, groovy, node, go, cmake, ninja — and extend later, or **F6** only
      `makeOptLink` and the variables now, package definitions as each is needed.

### G. Bookkeeping on the share, optional

A small manifest in the share, written by the prepare run and read by `smi-versions` or a new
`smi-alternative-list`, saying which package versions it holds and when. Costs little and turns "which java is
in this pod" into one command. Pure addition, available on top of any solution, and easy to leave for later.

## 6. Comparison

|                                                 | A mount   | B links   | C one prefix | D prefix list | E share profiles |
|-------------------------------------------------|-----------|-----------|--------------|---------------|------------------|
| Files changed here                              | 0         | 0         | 175          | 175           | 1                |
| New commands                                    | 0         | 2         | 1            | 1             | 2                |
| Needs root at start                             | no        | **yes**   | no           | no            | no               |
| Needs writable `/opt`                           | no        | **yes**   | no           | no            | no               |
| Mix share and image per tool                    | per mount | per entry | **no**       | yes           | yes              |
| Helps non-profile scripts that hard-code `/opt` | yes       | yes       | no           | no            | **no**           |
| Works outside containers                        | —         | awkward   | yes          | yes           | yes              |
| Deployment files carry the tool list            | **yes**   | no        | no           | no            | no               |
| Works with a read-only root filesystem          | yes       | **no**    | yes          | yes           | yes              |

## 7. Recommendation

**B + F2, with F1 if source-built software is ever to be shared.**

The reasoning: the container already has a root window and uses it, so paying milliseconds there to redirect
`/opt` buys a solution that changes not one of the 175 files, keeps every existing profile, `ENV` and script
working, and makes the share serve anything that reads `/opt` rather than only what goes through a profile. F2
keeps the first wave to relocatable tarballs, which is exactly java, maven, node and their kind — the stated
use case — and avoids the prefix trap entirely. F1 later, by exporting the share at its serving path, opens the
rest without changing anything that B does.

**Choose D + F instead** if a runtime pod must ever run as non-root from PID 1, or on a read-only root
filesystem, or if the root window is to be removed altogether. D is the only option that mixes per tool, needs
no privileges at all and still keeps the tool list inside the toolset. The price is the 175-file sweep, which is
mechanical and reviewable but large.

**Choose E** if the share should be self-describing and the toolset should stay ignorant of it. It is the
smallest change in this repository of all and it composes with B: links for everything that reads `/opt`,
share-owned profiles for everything that does not.

**A is not a solution** at this scale, but is right for one or two tools and is worth keeping for exactly that.

## 8. What none of these fixes

- The 9 `dnf` packages and the 28 that install into `~/.local`, a `.venv` or the SMI lib directory cannot be
  served from a share by any of this. They stay in the image or stay per user. [Section 10](#10-packages-outside-opt)
  lists them one by one with the ways to bring most of them under `/opt`.
- The base images keep unpacking a JDK and a Node into `/opt` of their own. As long as they do, solution B has
  a directory in the way and the image stays fat. Thinning `setmy-info-rocky-java` and `-node` is a
  `setmy-info-docker` change, separate from everything here, and it is what finally makes the start fast.
- NFS ownership and permissions. A tarball keeps the uids of the archive — `/opt/openbao/bin/bao` owned by
  `1001:1001` is the standing example — and a share mounted into containers with different users will show that.
  The prepare run should finish by normalising ownership and setting `go+rX`.
- Nothing here verifies that what the share holds is what the container expects. That is what G would be for.

## 9. Decision sheet

Mark one solution and one value per option of it. Options not marked take the first value listed.

```
Solution:            [ ] A mount only   [x] B links   [ ] C one prefix   [ ] D prefix list   [ ] E share profiles
                     [ ] B + E          [ ] other combination: ______________________________

D1 mount path:       [x] P1 /opt/setmy.info/alternative
                     [ ] P2 /opt/setmy.info/software
                     [ ] P3 /mnt/software
                     [ ] other: ______________________________
     with an opt/ level inside it:            [x] yes   [ ] no
     server side export:  [x] /var/opt/setmy.info/software   [ ] /srv/setmy.info/software   [ ] other: ________
     override variable name: [x] SMI_ALTERNATIVE_DIR   [ ] SMI_OPT_DIR   [ ] other: ________

If B:   [x] B1 link every entry        [ ] B2 link only SMI_ALTERNATIVE_PACKAGES
        [x] B3 skip and report a directory in the way   [ ] B4 remove it   [ ] B5 fail
        [ ] B6 the image's root script calls it         [x] B7 smi-docker-command calls it

If C:   [ ] C1 SMI_OPT_DIR   [ ] C2 SMI_ALTERNATIVE_DIR   [ ] C3 SMI_SOFTWARE_DIR
        [ ] C4 bare ${VAR}, default exported from profile.d   [ ] C5 ${VAR:-/opt} in every profile

If D:   [ ] D1 space-separated   [ ] D2 colon-separated
        [ ] D3 function in profiles.sh   [ ] D4 function in a new opt.sh
        [ ] D5 fall back to /opt/<name>  [ ] D6 resolve to empty

If E:   [ ] E1 home, share, system   [ ] E2 share, home, system
        [ ] E3 generated profiles    [ ] E4 hand-written only   [ ] E5 generated, hand-written overrides

Install side F:      [ ] yes, needed   [ ] not now
        prefix trap: [ ] F1 prepare at the serving path   [ ] F2 relocatable software only
                     [ ] F3 prepare inside a container, as a k8s job
        scope:       [ ] F4 all 71 package files   [ ] F5 first wave only   [ ] F6 makeOptLink and variables only
        first wave:  ______________________________________________  (default: jdk* mvn* gradle* groovy node go cmake ninja)

Manifest G:          [ ] yes   [ ] later

Thin the base images in setmy-info-docker:   [ ] yes, as a follow-up   [ ] leave them as they are
```

## 10. Packages outside `/opt`

Added 2026-12-27. Every `.package` file was checked for where its install function puts the software, and the
vendor installers it runs were read for where they put theirs. Solution B serves only what lives under `/opt`,
`/opt/setmy.info` excepted, so everything below is either not served by the share today or served only by
luck. The packages that install fully under `/opt` (most tarballs, `llama`, `ollama`, `vllm`, the source
builds) are not listed. `all` (a list), `jenkins_home` and `nsis` (no install step) have nothing to serve.

### 10.1 What installs elsewhere

| Package                               | Installs to today                                                                           | How                            | Way out, 10.2 |
|---------------------------------------|---------------------------------------------------------------------------------------------|--------------------------------|---------------|
| `claude`                              | `~/.local/bin/claude`, `~/.local/share/claude/versions`                                     | vendor `install.sh`            | S1            |
| `cursor`                              | `~/.local/bin/{cursor-agent,agent}`, `~/.local/share/cursor-agent/versions`                 | vendor `install`               | S1            |
| `codex`                               | `~/.local/bin` (`CODEX_INSTALL_DIR`), `~/.codex`                                            | vendor `install.sh`            | S2, S1        |
| `antigravity`                         | `~/.local/bin/agy`                                                                          | vendor `install.sh` (`--dir`)  | S2            |
| `qwen`                                | not checked: the TLS certificate of its OSS host did not verify from here                   | vendor `install.sh`            | S1 probably   |
| `codewhale`                           | the prefix of the `node` on the PATH, so inside `/opt/node-VERSION`                         | `npm install -g`               | S9            |
| `hf`                                  | `/opt/hf/cli/venv`, but the command link in `/usr/local/bin/hf`                             | vendor `install.sh`            | S2            |
| `opentofu`                            | `/opt/opentofu` unversioned, link `/usr/local/bin/tofu`                                     | vendor `install.sh standalone` | S2            |
| `awscli`                              | `/usr/local/aws-cli`, links in `/usr/local/bin`                                             | vendor `aws/install`           | S2            |
| `kubectl`                             | `/usr/bin/kubectl`                                                                          | `dnf`                          | S3            |
| `minikube`                            | `/usr/bin/minikube`                                                                         | `rpm`                          | S3            |
| `vscode`                              | `/usr/share/code`, `/usr/bin/code`                                                          | `dnf` of the RPM               | S3            |
| `dvc`                                 | `/usr/bin/dvc`, `/usr/lib/dvc`                                                              | `dnf`, vendor repository       | S5            |
| `libreoffice`                         | `/opt/libreofficeX.Y` and `/usr/bin`, `/usr/share` integration                              | `dnf` of the RPMs              | S4            |
| `docker`                              | system packages, daemon and service                                                         | `dnf`, vendor repository       | S8, CLI by S3 |
| `k3s`                                 | `/usr/local/bin/k3s`, systemd unit, firewall rules                                          | vendor binary                  | S8            |
| `nginx`                               | system package and service                                                                  | `dnf`                          | S8            |
| `neo4j`                               | system package and service                                                                  | `dnf`, vendor repository       | S8 or S3      |
| `opensearch`                          | system package and service                                                                  | `dnf`, vendor repository       | S8 or S3      |
| `opensearch-dashboard`                | system package and service                                                                  | `dnf`, vendor repository       | S8 or S3      |
| `jupyter`                             | the `.venv` of the current project                                                          | `smi-prepare-venv`             | S5            |
| `mcp`                                 | the `.venv` of the current project                                                          | `smi-prepare-venv`             | S6            |
| `pytorch`                             | the `.venv` of the current project                                                          | `smi-prepare-venv`             | S6            |
| `scikit`                              | the `.venv` of the current project                                                          | `smi-prepare-venv`             | S6            |
| `tensorflow`                          | the `.venv` of the current project                                                          | `smi-prepare-venv`             | S6            |
| `tinker`                              | the `.venv` of the current project                                                          | `smi-prepare-venv`             | S6            |
| `derby`, `h2`, `pgjdbc`, `sqlitejdbc` | `$(smi-lib-location)/jdbc`, inside `/opt/setmy.info`                                        | copy of the jar                | S7            |
| `greenmail`, `jenkins`, `jpm`         | `$(smi-lib-location)`                                                                       | copy of the jar or war         | S7            |
| `selenium`                            | the jar in `$(smi-lib-location)`, `chromedriver` and `geckodriver` in `$(smi-bin-location)` | copy                           | S7, S3        |
| `smi`                                 | the toolset RPM itself, `/opt/setmy.info`                                                   | `rpm`                          | stays         |

Smaller host integration that is fine to keep outside: `camundam` writes `/usr/share/applications/camundam.desktop`,
`forgejo` prints how to enable its systemd unit. Neither is software the share would serve.

The profiles follow the installs: `claude.profile` and `antigravity.profile` put `~/.local/bin` on the PATH,
so even with the binary on the share they would not find it.

**Done (2026-12-28):** `kubectl` and `minikube` by S3 from their release binaries, checked against the
published `.sha256` files, the first packages with a checksum check (`verifySha256` of `packages.sh`); `vscode`
by S3 from the tar.gz, checked against the SHA-256 of the VS Code update API; `hf`, `opentofu`, `awscli`,
`antigravity` and `codex` by S2. Each is in `/opt/NAME-VERSION` (`/opt/hf` stays unversioned, as its installer
replaces its venv itself) with a profile; `antigravity.profile` no longer names `~/.local/bin`. Left from the
table: S1 for `claude`, `cursor`, `qwen`, S9 `codewhale`, S5, S6, S7, S4, and `docker` stays as it is.

### 10.2 Ways to bring them under `/opt`

Each way keeps the rule of the rest of the toolset: the software in `/opt/NAME-VERSION`, `/opt/NAME` a link
made by `makeOptLink`, and a profile that puts `/opt/NAME/bin` on the PATH. A `/usr/local/bin` or `~/.local/bin`
link is what breaks the share, because `smi-alternative-activate` links only `/opt` entries.

**S1. Redirect `HOME` for a vendor installer.** The pattern of `llama.package`: the download step runs the
official installer with `HOME` set to a staging directory, so its `~/.local/...` lands there, and the install
step copies the result into `/opt/NAME-VERSION/bin`. The installer stays the official one and still checks its
checksums; the real home is untouched.

- Fits `claude` (the binary is self-contained), `cursor` (a versions directory plus links: copy the versions
  directory, rebuild the links) and most likely `qwen`.
- The tools update themselves into `~/.local` at runtime. That has to be switched off in the profile, for
  example `DISABLE_AUTOUPDATER=1` for Claude Code, or the first run puts a private copy back into the home
  directory. Updates then come from the package version, like every other package.
- Their settings and state, `~/.claude`, `~/.codex`, `~/.cursor`, stay per user; that is data, not software.
- For `claude` there is also the direct way the installer itself takes: download the release binary of
  `https://downloads.claude.ai/claude-code-releases` and check it against the SHA-256 of the release manifest.
  It is shorter, but re-implements the installer, so S1 is preferred.

**S2. Use the installer's own prefix option.** Several installers already take a target:

| Package       | Option                                                                                                  |
|---------------|---------------------------------------------------------------------------------------------------------|
| `antigravity` | `install.sh --dir /opt/antigravity-VERSION/bin`                                                         |
| `codex`       | `CODEX_INSTALL_DIR=/opt/codex-VERSION/bin`; `CODEX_HOME` stays per user                                 |
| `awscli`      | `aws/install --install-dir /opt/awscli-VERSION --bin-dir /opt/awscli-VERSION/bin`                       |
| `opentofu`    | `install-opentofu.sh --install-method standalone --install-path /opt/opentofu-VERSION --symlink-path -` |
| `hf`          | `HF_CLI_BIN_DIR=/opt/hf/bin` instead of `/usr/local/bin`, and an `hf.profile`                           |

These are the cheapest changes: one line in the package and a two-line profile each. Unversioned installers
(`antigravity`, `codex`, `hf`) need the version read after the install, from `--version`, to name the directory,
or a fixed `/opt/NAME` with no version.

**S3. Take the vendor's release binary or tarball instead of the distribution package.** The pattern of
`ollama.package`: the same artifact the vendor's installer or repository delivers, unpacked to `/opt`.

- `kubectl`: `https://dl.k8s.io/release/vVERSION/bin/linux/amd64/kubectl` with its `.sha256`.
- `minikube`: the `minikube-linux-amd64` release binary.
- `vscode`: the `code-stable-x64` tar.gz of the release; the desktop file stays a host matter.
- `docker`: the CLI only, from `https://download.docker.com/linux/static/stable/x86_64/`, for containers that
  talk to a socket. The daemon stays on the host (S8).
- `chromedriver`, `geckodriver` of `selenium`: `/opt/chromedriver-VERSION`, `/opt/geckodriver-VERSION`, on the
  PATH by profile, instead of a copy into the SMI bin directory.
- `neo4j`, `opensearch`, `opensearch-dashboard`: they have tarball distributions that run from `/opt`, if they
  are wanted as tools rather than as services.

**S4. Unpack an RPM instead of installing it.** `rpm2cpio FILE.rpm | cpio -idm` into a staging directory and
move its `/opt` part. The LibreOffice RPMs already put the program in `/opt/libreofficeX.Y`; only the `/usr`
desktop integration RPM is left out. Works for RPMs whose files are relocatable and that need no scriptlets.

**S5. One venv per tool under `/opt`.** The pattern of `vllm.package`: `python3 -m venv /opt/NAME-VERSION/venv`,
`pip install NAME==VERSION`, and `/opt/NAME-VERSION/bin/NAME` linked to the command, so only the command gets
on the PATH. For pip packages that are command-line tools: `dvc` (it is on PyPI), `jupyter` (the `jupyter`
command with JupyterLab), and the command-line part of `mcp`. The venv links to the `python3` it was made
with, so `/opt/python` has to be served too, which it is.

**S6. A wheelhouse on the share for project venvs.** The library packages (`pytorch`, `scikit`, `tensorflow`,
`tinker`, the libraries of `mcp`) belong in the venv of a project, and that stays. What the share can serve is
the download: `pip download -r NAME-requirements.txt -d /opt/wheels-NAME-VERSION` once, and
`smi-prepare-venv` with `PIP_FIND_LINKS=/opt/wheels` (and `PIP_NO_INDEX=1` when offline) installs from it.
PyTorch's several GiB then come from the share instead of the network in every container. Wheels are tied to
the Python version and the platform; one wheelhouse per Python minor version.

**S7. Jars under `/opt`, the SMI lib directory linking to them.** `/opt/setmy.info` is the toolset itself and
`smi-alternative-activate` skips it on purpose, so a jar copied into `$(smi-lib-location)` is only in the image
it was installed in. Instead: `/opt/h2-VERSION/h2.jar`, `/opt/h2` the link, and
`$(smi-lib-location)/jdbc/h2.jar` a symbolic link to `/opt/h2/h2.jar`, which resolves once the share is
activated. Same for `derby`, `pgjdbc`, `sqlitejdbc`, `greenmail`, `jenkins`, `jpm` and the selenium jar. The
commands that use them keep their paths.

**S8. Services stay out of the share.** `docker` (daemon), `k3s`, `nginx`, and `neo4j`, `opensearch`,
`opensearch-dashboard`, `forgejo` as services, need users, units, ports and state on a host. They belong in the
host install or in their own container images, not in a tool share. `freenginx` already shows the tool
variant under `/opt` for nginx.

**S9. npm packages with their own prefix.** `npm install -g --prefix /opt/NAME-VERSION NAME@VERSION` puts the
package in `/opt/NAME-VERSION/lib/node_modules` and its command in `/opt/NAME-VERSION/bin`, so `codewhale` no
longer lives inside the `node` directory, where it disappears with the next `node` version. It still needs a
`node` on the PATH, which the share serves.

### 10.3 Proposed order

1. S2 for `hf`, `opentofu`, `awscli`, `antigravity`, `codex`: a line each.
2. S3 for `kubectl`, `minikube` and the selenium drivers, S9 for `codewhale`.
3. S1 for `claude`, `cursor`, `qwen`, with the self-update switched off in their profiles, and the profiles
   moved from `~/.local/bin` to `/opt/NAME/bin`.
4. S5 for `dvc` and `jupyter`, S7 for the jars.
5. S6, the wheelhouse, when the Python images are thinned.
6. S4 for `libreoffice` and S3 for `vscode`, if desktop tools are wanted from the share at all.
7. S8 stays as it is.

```
Way per package, mark what to do:
S1 HOME redirect:      [ ] claude   [ ] cursor   [ ] qwen
S2 installer prefix:   [ ] hf   [ ] opentofu   [ ] awscli   [ ] antigravity   [ ] codex
S3 release binary:     [ ] kubectl   [ ] minikube   [ ] vscode   [ ] docker CLI   [ ] selenium drivers
                       [ ] neo4j   [ ] opensearch   [ ] opensearch-dashboard
S4 unpacked RPM:       [ ] libreoffice
S5 tool venv:          [ ] dvc   [ ] jupyter   [ ] mcp
S6 wheelhouse:         [ ] yes   [ ] later
S7 jars under /opt:    [ ] all   [ ] jdbc drivers only   [ ] later
S9 npm prefix:         [ ] codewhale
Unversioned installers (antigravity, codex, hf): [ ] version read after install   [ ] fixed /opt/NAME
```

## 11. Using it today

Added 2026-12-30, after solution B and `smi-container-run`. What works now, end to end, and what is still done
by hand because the install side F is not built.

### 11.1 What is in place

| Piece                                     | What it does                                                                                                                                                                                             |
|-------------------------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `/var/opt/setmy.info/software`            | The share on the server, `$(smi-var-location)/software`. The RPM and deb packages make it, with the SELinux type `container_ro_file_t` (TODO(SMI-K8S-NODE-SETUP)).                                       |
| `/opt/setmy.info/alternative`             | The mount point in an image, empty in the package; `smi-alternative-location` prints it, `SMI_ALTERNATIVE_DIR` overrides it.                                                                             |
| `<share>/opt/<name>`                      | The software, one level down, mirroring `/opt`: `<share>/opt/maven`, `<share>/opt/jdk`.                                                                                                                  |
| `smi-alternative-activate`                | Links every entry of `<mount>/opt` into `/opt`, the share winning over links, skipping and reporting real directories in the way. `SMI_ALTERNATIVE_OPT_TARGET` links into another directory, for a test. |
| `smi-docker-command`, `smi-container-run` | Run `smi-alternative-activate` as root at the start of a container, before the root drop.                                                                                                                |
| `smi-k8s-job-apply`, `smi-k8s-download`   | Mount `SMI_K8S_ALTERNATIVE_PATH`, default `$(smi-var-location)/software`, read-only at `/opt/setmy.info/alternative`.                                                                                    |

### 11.2 Filling the share by hand

`smi-install-package` installs into `/opt` only, so until F exists each package is unpacked into the share the
way its `.package` file unpacks it into `/opt`, from the archive `smi-download-package` already downloaded:

1. `smi-download-package mvn jdk node`.
2. Unpack each archive into `<share>/opt`. Its archive and directory names are in its `.package` file in
   `$(smi-packages-location)`.
3. Make the link name the profile uses as a **relative** link: `maven -> apache-maven-3.10.3`. An absolute link,
   as `makeOptLink` makes in `/opt`, resolves to the container's own `/opt` and not into the share.
4. `chown -R root:root` and `chmod -R go+rX`, as archives keep the owner ids they were made with (section 8).

```sh
SHARE=$(smi-var-location)/software
PKG=$(smi-home-packages-location)
sudo mkdir -p "${SHARE}/opt"
sudo tar -xzf "${PKG}/apache-maven-3.10.3-bin.tar.gz" -C "${SHARE}/opt"
sudo ln -sfn apache-maven-3.10.3 "${SHARE}/opt/maven"
sudo tar -xzf "${PKG}/openjdk-27.0.1.1_linux-x64_bin.tar.gz" -C "${SHARE}/opt"
sudo ln -sfn jdk-27.0.1.1 "${SHARE}/opt/jdk"
sudo tar -xJf "${PKG}/node-v26.15.1-linux-x64.tar.xz" -C "${SHARE}/opt"
sudo ln -sfn node-v26.15.1-linux-x64 "${SHARE}/opt/node"
sudo chown -R root:root "${SHARE}/opt"
sudo chmod -R go+rX "${SHARE}/opt"
```

An upgrade unpacks the new version beside the old one and moves the link; containers started afterwards get
it. Only relocatable archives work this way (F2): the source-built `python`, `erlang` and `elixir` keep their
prefix (the prefix trap in F).

What a container would get, tried without a container and without touching `/opt`:

```sh
mkdir -p "$HOME/opt-test"
SMI_ALTERNATIVE_DIR=$(smi-var-location)/software SMI_ALTERNATIVE_OPT_TARGET=$HOME/opt-test smi-alternative-activate
"$HOME/opt-test/maven/bin/mvn" -v
```

The same steps are in `smi-alternative-location(1)`, section PREPARING THE SHARE; `smi-install-package(1)`,
section INSTALL LOCATION, points there.

### 11.3 Still open

- **F, the install side:** `SMI_OPT_DIR` and `SMI_SUDO` in `packages.sh`, relative links from `makeOptLink`,
  and the package files of a first wave, so that `SMI_OPT_DIR=$(smi-var-location)/software/opt smi-install-package
  mvn jdk node` replaces 11.2. Its line in the decision sheet is still unmarked.
- **G**, the manifest, and the thinning of the base images (section 8).
- The packages outside `/opt` (section 10).
