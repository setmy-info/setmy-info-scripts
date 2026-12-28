# Kubernetes job test cases

Manual test cases for `smi-k8s-job-apply`, `smi-k8s-download` and `smi-container-run` on a one-machine
k3s cluster, with the image `setmyinfo/setmy-info-rocky:latest`, which has the SMI toolset inside.

Every case runs two ways:

| Way   | Name               | How                                       | The command runs as                                                         |
|-------|--------------------|-------------------------------------------|-----------------------------------------------------------------------------|
| **A** | Simple, root       | `smi-k8s-job-apply IMAGE COMMAND`         | root, the USER of the base image, with no capabilities                      |
| **B** | Root de-escalation | `smi-k8s-job-apply -p microservice IMAGE` | root first (links, `-r ROOT_SCRIPT`), then `microservice` through `setpriv` |

The man pages `smi-k8s-job-apply(1)`, `smi-k8s-download(1)` and `smi-container-run(1)` describe the
behaviour. This file only lists what to run and what to expect.

## 1. Preparation on the host

```sh
smi-version                                    # host toolset, same version as in the image
kubectl get nodes                              # k3s answers
ls -ldZ "$(smi-k8s-volume-location)"           # /var/opt/setmy.info/jobs, made by the RPM, container_file_t
id -g                                          # the job group, your own group
```

If the jobs directory is missing (a `make install` instead of the RPM), create it:

```sh
sudo mkdir -p /var/opt/setmy.info/jobs
sudo semanage fcontext -a -t container_file_t "/opt/setmy.info/jobs(/.*)?"
sudo restorecon -R /var/opt/setmy.info/jobs
```

Optional: apply the network policy, which keeps the pods away from private addresses. Downloads from the
internet still work:

```sh
kubectl apply -n default -f "$(smi-k8s-location)/policies/jobs-network-policy.yaml"
```

With the policy, the k3s policy controller (kube-router) lets a new pod out only a moment after it starts,
and rejects its connections until then. A command that connects at once can fail with curl exit 7 (`Failed to connect`),
mostly when several pods start together, as in T-06. `smi-k8s-download` and
`smi-download` retry with `--retry 5 --retry-delay 1 --retry-all-errors`, on every error, because the
rejection is not always a refused connection. The raw curl commands below do the same. Run the cases with
the policy applied. Deleting it only hides the problem.

The variables and helpers used below. Paste them into a bash shell:

```sh
IMAGE=setmyinfo/setmy-info-rocky:latest
JOBS=$(smi-k8s-volume-location)
INSTALL_CAPS="CHOWN, DAC_OVERRIDE, FOWNER, SETFCAP, SETUID, SETGID, SETPCAP"
a() { smi-k8s-job-apply -w "$@" ; }                     # way A, root directly
b() { smi-k8s-job-apply -w -p microservice "$@" ; }     # way B, root, then microservice
clean() {                                               # cleanup step of a test case
    kubectl delete jobs -n default -l smi-job --ignore-not-found
    for P in "$@"; do
        P=${P#"${JOBS}/"}
        case "${P}" in
            job-?*) sudo rm -rf "${JOBS:?}/${P%%/*}" ;;
            *) echo "Not in a job directory: ${P}" >&2 ;;
        esac
    done
}
```

`-w` waits, prints the job log to stderr and the job directory to stdout, so `DIR=$(a ...)` keeps the
directory. The exit code is 0 when the job completed, 2 when it failed and 1 on a usage or Kubernetes error.

Each test case ends with a **Cleanup** step, so the next case starts from an empty job and pod list:

- `clean DIR|FILE ...` deletes the jobs of `smi-k8s-job-apply`, all of those with the `smi-job` label.
  Kubernetes deletes their pods with them, so the pod list is empty again. The cases run one after the
  other, so these are the jobs of the current case.
- It then removes the job directories it is given: a job directory, or a file in one as `smi-k8s-download`
  prints it. Anything outside `${JOBS}/job-*` is refused.
- It removes with `sudo`, because way A leaves root's subdirectories that you cannot remove (see T-04).
- The cases save the directories they make into variables, so the cleanup knows them.

Without the cleanup, finished jobs and their pods go away after `SMI_K8S_TTL`, 24 hours by default. The
job directories stay until they are removed. For a test session, a shorter TTL also helps:

```sh
export SMI_K8S_TTL=600
```

## 2. Test cases

Each case gives the A and B commands and what to expect. Write the result in the table in section 4.

### T-01 YAML without applying

```sh
SMI_K8S_PRINT=1 smi-k8s-job-apply -d test-t01-a "${IMAGE}" id
SMI_K8S_PRINT=1 smi-k8s-job-apply -d test-t01-b -p microservice "${IMAGE}" id
```

- A: `command: ["id"]`, no `runAsUser`, `capabilities: drop: [ ALL ]` with no `add` line.
- B: `command: ["smi-container-run", "-u", "microservice", "id"]`, `runAsUser: 0`, `runAsGroup: 0`,
  `add: [ SETUID, SETGID, SETPCAP ]`.
- Both: `supplementalGroups` is your `id -g`, and `seLinuxOptions.level` is set on SELinux.

Cleanup: no job was applied, but the job directories were made:

```sh
clean "${JOBS}/job-test-t01-a" "${JOBS}/job-test-t01-b"
```

### T-02 Toolset version in the image

```sh
DIR_A=$(a "${IMAGE}" smi-version)
DIR_B=$(b "${IMAGE}" smi-version)
```

Expected: both print the version you published, the same as on the host.

Cleanup:

```sh
clean "${DIR_A}" "${DIR_B}"
```

### T-03 Identity, capabilities and sudo

```sh
CHECK='id; grep -E "^(CapEff|CapBnd|NoNewPrivs)" /proc/self/status; ls -l /usr/bin/sudo /etc/sudoers 2>&1; pwd'
DIR_A=$(a "${IMAGE}" sh -c "${CHECK}")
DIR_B=$(b "${IMAGE}" sh -c "${CHECK}")
```

- A: `uid=0(root)`, `CapEff: 0000000000000000`, `CapBnd` also all zero (every capability dropped),
  `NoNewPrivs: 1`. sudo is still there if the image has it, but gives nothing. `pwd` is
  `/var/opt/setmy.info/job`.
- B: `uid=` the id of `microservice`, with your job group in `groups=`, `CapEff` and `CapBnd` zero,
  `NoNewPrivs: 1`. `/usr/bin/sudo` and `/etc/sudoers` are `No such file or directory`.

Cleanup:

```sh
clean "${DIR_A}" "${DIR_B}"
```

### T-04 Writing into the job directory and cleaning it up from the host

```sh
WRITE='echo hello > hello.txt; mkdir -p sub; echo x > sub/x.txt; ls -la . sub'
DIR_A=$(a "${IMAGE}" sh -c "${WRITE}"); ls -la "${DIR_A}" "${DIR_A}/sub"
DIR_B=$(b "${IMAGE}" sh -c "${WRITE}"); ls -la "${DIR_B}" "${DIR_B}/sub"
rm -rf "${DIR_A}"; echo "A rm: $?"
rm -rf "${DIR_B}"; echo "B rm: $?"
```

- Both: the files have your group (the directory is setgid, mode `2770`), and you can read them.
- A: files are `root:yourgroup` with mode `644` (image umask 022). `rm -rf` fails on `sub/x.txt`, because
  `sub` is root's and not group-writable. This is documented, so it is a pass.
- B: files are `microservice:yourgroup`, group-writable (umask 002), and `rm -rf` succeeds.

Cleanup, with `sudo` for what way A left:

```sh
clean "${DIR_A}" "${DIR_B}"
```

### T-05 Single download with smi-k8s-download

```sh
FILE_A=$(SMI_K8S_DOWNLOAD_USER= smi-k8s-download https://dl.k8s.io/release/stable.txt)     # A
FILE_B=$(smi-k8s-download https://dl.k8s.io/release/stable.txt)                            # B, default microservice
ls -la "${FILE_A}" "${FILE_B}"; cat "${FILE_A}" "${FILE_B}"
```

Expected: each prints `.../job-UUID/stable.txt` and exits 0. `cat` of the file on the host shows `v1.x.y`.
In A the file is `root:yourgroup`, in B it is `microservice:yourgroup`.

Cleanup:

```sh
clean "${FILE_A}" "${FILE_B}"
```

### T-06 Parallel downloads into one job directory

```sh
URLS="https://dl.k8s.io/release/stable.txt
https://www.rfc-editor.org/rfc/rfc9110.txt
https://www.gnu.org/licenses/gpl-3.0.txt
https://dl.k8s.io/release/v1.38.0/bin/linux/amd64/kubectl.sha256"
for WAY in A B; do
    DIR=$(smi-k8s-job-dir "test-t06-$(echo ${WAY} | tr A-Z a-z)")
    set --
    for URL in ${URLS}; do set -- "$@" "${URL}:${DIR}"; done
    if [ ${WAY} = A ]; then SMI_K8S_DOWNLOAD_USER= smi-k8s-download "$@"; else smi-k8s-download "$@"; fi
    echo "${WAY} exit: $?"; ls -la "${DIR}"
done
```

- Expected: four jobs at the same time (`kubectl get pods -w` in another terminal shows them together),
  four paths printed, exit 0, and four files in each directory.
- The job id is the same for all four (`kubectl get jobs -l smi-job-id=test-t06-a`).

Cleanup:

```sh
clean "${JOBS}/job-test-t06-a" "${JOBS}/job-test-t06-b"
```

### T-07 Parallel downloads, each into its own job directory, with renaming

```sh
FILES_A=$(SMI_K8S_DOWNLOAD_USER= smi-k8s-download \
    "https://www.gnu.org/licenses/gpl-3.0.txt" \
    "https://www.rfc-editor.org/rfc/rfc9110.txt:$(smi-k8s-job-dir):docs/http.txt")    # A
FILES_B=$(smi-k8s-download \
    "https://www.gnu.org/licenses/gpl-3.0.txt" \
    "https://www.rfc-editor.org/rfc/rfc9110.txt:$(smi-k8s-job-dir):docs/http.txt")    # B
echo "${FILES_A}"; echo "${FILES_B}"
```

Expected: two different job directories. The second file is `docs/http.txt`; curl's `--create-dirs` makes
`docs`. In A, `docs` is root's (see T-04).

Cleanup:

```sh
clean ${FILES_A} ${FILES_B}
```

### T-08 Download failure

```sh
DIR_A=$(smi-k8s-job-dir test-t08-a)
DIR_B=$(smi-k8s-job-dir test-t08-b)
SMI_K8S_DOWNLOAD_USER= smi-k8s-download "https://dl.k8s.io/release/does-not-exist.txt:${DIR_A}" "https://dl.k8s.io/release/stable.txt:${DIR_A}"; echo "A exit: $?"
smi-k8s-download "https://dl.k8s.io/release/does-not-exist.txt:${DIR_B}" "https://dl.k8s.io/release/stable.txt:${DIR_B}"; echo "B exit: $?"
```

Expected: `stable.txt` is printed. For the other one, `Download failed: URL` and the curl error
(`The requested URL returned error: 404`) go to stderr. Exit 2. The failed one takes about 5 seconds
longer, because `--retry-all-errors` retries a 404 too. The failed job is left in the list as
`Error`. The directories are made in advance, because `smi-k8s-download` does not print the directory
of a failed download.

Cleanup:

```sh
clean "${DIR_A}" "${DIR_B}"
```

### T-09 Parallel jobs without waiting (many jobs, then wait for all)

```sh
DIRS=
for HOST in example.com example.org example.net; do
    DIRS="${DIRS} $(smi-k8s-job-apply "${IMAGE}" sh -c "curl -sSI --retry 5 --retry-delay 1 --retry-all-errors https://${HOST} > ${HOST}.txt")"                  # A
    DIRS="${DIRS} $(smi-k8s-job-apply -p microservice "${IMAGE}" sh -c "curl -sSI --retry 5 --retry-delay 1 --retry-all-errors https://${HOST} > ${HOST}.txt")"  # B
done
kubectl wait --for=condition=complete job -l smi-job=hostpath --timeout=300s
kubectl get jobs -l smi-job=hostpath
for DIR in ${DIRS}; do ls -la "${DIR}"; done
```

Expected: the six jobs start at once and complete, and each of the six directories has one `HOST.txt`
with HTTP headers.

Cleanup:

```sh
clean ${DIRS}
```

### T-10 Two steps in one job directory: download, then check the checksum

```sh
DIRS=
for WAY in a b; do
    DIR=$(smi-k8s-job-dir); DIRS="${DIRS} ${DIR}"
    ${WAY} -d "${DIR}" "${IMAGE}" curl -LfsS --retry 5 --retry-delay 1 --retry-all-errors -o kubectl.sha256 https://dl.k8s.io/release/v1.38.0/bin/linux/amd64/kubectl.sha256
    ${WAY} -d "${DIR}" "${IMAGE}" curl -LfsS --retry 5 --retry-delay 1 --retry-all-errors -o kubectl https://dl.k8s.io/release/v1.38.0/bin/linux/amd64/kubectl
    ${WAY} -d "${DIR}" "${IMAGE}" sh -c 'echo "$(cat kubectl.sha256)  kubectl" | sha256sum -c -'
    echo "${WAY} exit: $?"; ls -la "${DIR}"
done
```

Expected: `kubectl: OK` in the log of the third job, and exit 0 both ways. About 60 MB, so it is within the
default 1 GiB.

Cleanup:

```sh
clean ${DIRS}
```

### T-11 Parallel downloads inside one pod with smi-download

```sh
PAR='smi-download https://www.gnu.org/licenses/gpl-3.0.txt gpl.txt &
smi-download https://www.rfc-editor.org/rfc/rfc9110.txt rfc9110.txt &
smi-download https://dl.k8s.io/release/stable.txt stable.txt &
wait; ls -la'
DIR_A=$(a "${IMAGE}" sh -c "${PAR}")
DIR_B=$(b "${IMAGE}" sh -c "${PAR}")
a -d "${DIR_A}" "${IMAGE}" sh -c "${PAR}"
b -d "${DIR_B}" "${IMAGE}" sh -c "${PAR}"
```

Expected: three files in the job directory and exit 0. The second run, with `-d` of the same directory,
skips the existing files, because smi-download does not fetch a file that is already there: there are no
`Downloading:` lines in its log.

Cleanup:

```sh
clean "${DIR_A}" "${DIR_B}"
```

### T-12 dnf install as root

The root phase needs more capabilities than the defaults to install RPMs. dnf also needs more memory and
ephemeral storage for its metadata.

```sh
export SMI_K8S_MEMORY_LIMIT=2Gi SMI_K8S_STORAGE_LIMIT=3Gi SMI_K8S_DEADLINE=1800
DIR_A=$(SMI_K8S_CAPABILITIES="${INSTALL_CAPS}" a "${IMAGE}" sh -c 'dnf -y install jq && jq --version && id -un')
DIR_B=$(SMI_K8S_CAPABILITIES="${INSTALL_CAPS}" b -r "dnf -y install jq" "${IMAGE}" sh -c 'jq --version && id -un')
unset SMI_K8S_MEMORY_LIMIT SMI_K8S_STORAGE_LIMIT SMI_K8S_DEADLINE
```

- A: dnf output, then `jq-1.x` and `root`.
- B: the dnf output of the root script and `jq-1.x` in the log, then `microservice`. jq was installed as root
  and is used as microservice.
- In B, `SMI_K8S_CAPABILITIES` replaces the default, so it has to keep `SETUID, SETGID, SETPCAP`.
  `INSTALL_CAPS` has them.

Negative check, A without extra capabilities:

```sh
DIR_N=$(SMI_K8S_MEMORY_LIMIT=2Gi SMI_K8S_STORAGE_LIMIT=3Gi a "${IMAGE}" sh -c 'dnf -y install jq'); echo "exit: $?"
```

Expected: it fails, typically on a chown or on writing a root-only file. Write down the error text. If it
passes, write that down too.

Cleanup:

```sh
clean "${DIR_A}" "${DIR_B}" "${DIR_N}"
```

### T-13 curl from dnf, when the image lacks it

The base image has curl. This case is for images that do not. A installs curl in the command itself, B
in the root script:

```sh
export SMI_K8S_MEMORY_LIMIT=2Gi SMI_K8S_STORAGE_LIMIT=3Gi
DIR_A=$(SMI_K8S_CAPABILITIES="${INSTALL_CAPS}" a "${IMAGE}" sh -c 'command -v curl || dnf -y install curl; curl -LfsS --retry 5 --retry-delay 1 --retry-all-errors -o stable.txt https://dl.k8s.io/release/stable.txt && cat stable.txt')
DIR_B=$(SMI_K8S_CAPABILITIES="${INSTALL_CAPS}" b -r "dnf -y install curl" "${IMAGE}" sh -c 'curl -LfsS --retry 5 --retry-delay 1 --retry-all-errors -o stable.txt https://dl.k8s.io/release/stable.txt && cat stable.txt')
unset SMI_K8S_MEMORY_LIMIT SMI_K8S_STORAGE_LIMIT
```

Expected: `v1.x.y` both ways. On the base image, dnf reports curl as already installed.

Cleanup:

```sh
clean "${DIR_A}" "${DIR_B}"
```

### T-14 smi-download-package and smi-install-package (kubectl)

`kubectl.package` downloads the binary and its `.sha256`, checks it, and installs it to
`/opt/kubectl-1.38.0/bin` with the link `/opt/kubectl`. The install uses `sudo`, so the root phase installs
sudo first if the image lacks it.

`-r` is split into words with no shell, so the steps go into a script in the job directory. The pod reads
it through your group.

```sh
cat > "${HOME}/t14-root.sh" << 'END'
#!/bin/sh
set -e
command -v sudo > /dev/null || dnf -y install sudo
smi-download-package kubectl
smi-install-package kubectl
ls -la /opt/kubectl /opt/kubectl/bin
END
export SMI_K8S_MEMORY_LIMIT=2Gi SMI_K8S_STORAGE_LIMIT=3Gi SMI_K8S_DEADLINE=1800
DIRS=
for WAY in a b; do
    DIR=$(smi-k8s-job-dir); DIRS="${DIRS} ${DIR}"
    cp "${HOME}/t14-root.sh" "${DIR}/root.sh"
    if [ ${WAY} = a ]; then
        SMI_K8S_CAPABILITIES="${INSTALL_CAPS}" a -d "${DIR}" "${IMAGE}" sh -c 'sh ./root.sh && /opt/kubectl/bin/kubectl version --client && id -un'
    else
        SMI_K8S_CAPABILITIES="${INSTALL_CAPS}" b -d "${DIR}" -r "sh /var/opt/setmy.info/job/root.sh" "${IMAGE}" sh -c '/opt/kubectl/bin/kubectl version --client && id -un'
    fi
    echo "${WAY} exit: $?"
done
unset SMI_K8S_MEMORY_LIMIT SMI_K8S_STORAGE_LIMIT SMI_K8S_DEADLINE
```

- Both: the sha256 check passes (`kubectl-1.38.0: OK`), and the log shows `/opt/kubectl -> /opt/kubectl-1.38.0`
  and `Client Version: v1.38.0`.
- A: the last line is `root`.
- B: the last line is `microservice`. The package was installed as root, and microservice cannot install
  anything more, because sudo is gone.

The download goes to root's home in the pod (`/root/.setmy.info/packages`). That is in the writable layer,
so it counts towards `SMI_K8S_STORAGE_LIMIT`, and it is lost with the pod.

Cleanup:

```sh
clean ${DIRS}
rm -f "${HOME}/t14-root.sh"
```

### T-15 Secrets as environment variables

```sh
kubectl create secret generic smi-test --from-literal=SMI_TEST_VALUE=hello-smi
TEST='[ "${SMI_TEST_VALUE}" = hello-smi ] && echo secret-ok'
DIR_A=$(smi-k8s-job-apply -w -s smi-test "${IMAGE}" sh -c "${TEST}")
DIR_B=$(smi-k8s-job-apply -w -s smi-test -p microservice "${IMAGE}" sh -c "${TEST}")
kubectl get job -n default -l smi-job -o yaml | grep -A1 secretRef
```

- Expected: `secret-ok` both ways, and `kubectl get job -o yaml` shows only `secretRef: name: smi-test`,
  never the value.
- A missing Secret keeps the pod in `CreateContainerConfigError`, and `-w` keeps waiting until the
  deadline. Stop it with Ctrl-C:

```sh
smi-k8s-job-apply -w -d test-t15-missing -s nothing-here "${IMAGE}" true
kubectl get pods -n default -l smi-job-id=test-t15-missing
```

Cleanup, the Secret too:

```sh
clean "${DIR_A}" "${DIR_B}" "${JOBS}/job-test-t15-missing"
kubectl delete secret smi-test
```

### T-16 Alternatives share (optional, needs software in the share)

`$(smi-var-location)/software/opt` of the host is mounted read-only at `/opt/setmy.info/alternative`.

```sh
ls "$(smi-var-location)/software/opt"
DIR_A=$(a "${IMAGE}" sh -c 'ls -la /opt')
DIR_B=$(b "${IMAGE}" sh -c 'ls -la /opt')
```

Expected: A does not link anything into `/opt`, and B links each entry of the share into `/opt`. With an
empty share, both show the image's own `/opt`.

Cleanup:

```sh
clean "${DIR_A}" "${DIR_B}"
```

### T-17 Limits

```sh
DIRS=
DIRS="${DIRS} $(SMI_K8S_DEADLINE=10 a "${IMAGE}" sleep 60)"; echo "A exit: $?"
DIRS="${DIRS} $(SMI_K8S_DEADLINE=10 b "${IMAGE}" sleep 60)"; echo "B exit: $?"
DIRS="${DIRS} $(SMI_K8S_MEMORY_LIMIT=64Mi a "${IMAGE}" sh -c 'head -c 200m /dev/zero | tail > /dev/null')"; echo "A exit: $?"
DIRS="${DIRS} $(SMI_K8S_MEMORY_LIMIT=64Mi b "${IMAGE}" sh -c 'head -c 200m /dev/zero | tail > /dev/null')"; echo "B exit: $?"
kubectl get pods -n default -l smi-job
```

Expected: exit 2 each time. `kubectl describe job` shows `DeadlineExceeded` for the first two, and the pod
shows `OOMKilled` for the other two.

Cleanup:

```sh
clean ${DIRS}
```

## 3. Looking around and cleaning up everything

Looking around:

```sh
kubectl get jobs,pods -n default -l smi-job
kubectl logs -n default job/smi-job-UUID
ls -la "${JOBS}"
```

Everything at once, after an aborted case or at the end of a session. This removes every job directory,
including ones that do not belong to the tests:

```sh
kubectl delete jobs -n default -l smi-job       # the jobs and, with them, their pods
sudo rm -rf "${JOBS:?}"/job-*                   # sudo for the root files of way A
rm -f "${HOME}/t14-root.sh"
kubectl delete secret -n default smi-test --ignore-not-found
```

Deleting only the pods (`kubectl delete pods`) does not clean up: the jobs stay in the job list.

If the image is only local and not in a registry, import it into k3s and stop the pulls:

```sh
docker save "${IMAGE}" | sudo k3s ctr images import -
export SMI_K8S_PULL_POLICY=IfNotPresent
```

## 4. Results

| Test | Description                      | A root | B de-escalation | Notes |
|------|----------------------------------|--------|-----------------|-------|
| T-01 | YAML print                       |        |                 |       |
| T-02 | smi-version in the image         |        |                 |       |
| T-03 | Identity, capabilities, sudo     |        |                 |       |
| T-04 | Job directory write and cleanup  |        |                 |       |
| T-05 | Single download                  |        |                 |       |
| T-06 | Parallel downloads, one dir      |        |                 |       |
| T-07 | Parallel downloads, own dirs     |        |                 |       |
| T-08 | Download failure                 |        |                 |       |
| T-09 | Parallel jobs without waiting    |        |                 |       |
| T-10 | Two steps, checksum              |        |                 |       |
| T-11 | Parallel smi-download in one pod |        |                 |       |
| T-12 | dnf install as root              |        |                 |       |
| T-13 | curl from dnf                    |        |                 |       |
| T-14 | smi-download/install-package     |        |                 |       |
| T-15 | Secrets                          |        |                 |       |
| T-16 | Alternatives share               |        |                 |       |
| T-17 | Deadline and memory limit        |        |                 |       |

## 5. When something fails

| Symptom                                                  | Likely cause                                                                                                                    |
|----------------------------------------------------------|---------------------------------------------------------------------------------------------------------------------------------|
| Pod `CreateContainerError`, hostPath type check failed   | the jobs directory is missing on the node, see section 1                                                                        |
| `Permission denied` in `/var/opt/setmy.info/job`         | SELinux label or level: `ls -Z` of the job directory, and `smi-k8s-job-dir ID` again restores it. Or the job group is not yours |
| `ErrImagePull` / `ImagePullBackOff`                      | registry not reachable with `Always`, see the import in section 3                                                               |
| B: `setpriv: ... Operation not permitted`                | `SMI_K8S_CAPABILITIES` was set without `SETUID, SETGID, SETPCAP`                                                                |
| dnf or install fails on chown or permissions             | add `CHOWN, DAC_OVERRIDE, FOWNER`, see T-12                                                                                     |
| `sudo: unable to set supplementary group IDs` or similar | `SETUID, SETGID` missing from the root phase                                                                                    |
| dnf killed, or `Evicted` for ephemeral storage           | raise `SMI_K8S_MEMORY_LIMIT` and `SMI_K8S_STORAGE_LIMIT`                                                                        |
| curl exit 7 at once, some pods only                      | network policy at pod start, see section 1: retry options missing                                                               |
| `-w` never returns                                       | the pod never started: `kubectl describe pod -l smi-job-id=...`                                                                 |
