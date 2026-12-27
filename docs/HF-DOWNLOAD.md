# A small test of smi-hf-dl

How to try the Hugging Face downloader `smi-hf-dl` with a small model, from a dry run to a
pinned download. The full reference is `man smi-hf-dl` and `man smi-hf-models-location`.

## Do I need an account and a login?

No, not for this test. Public models, such as all the Qwen models below, are downloaded
anonymously by both backends.

You need an account only for:

- **Gated models**, for example `meta-llama/*`. You have to accept the licence on the model page
  first, while logged in.
- **Private repositories.**
- **Higher rate limits.** Anonymous downloads have lower limits, which large downloads can reach.

For those cases:

1. Register at https://huggingface.co/join.
2. Accept the licence on the model page, if the model is gated.
3. Create a token at https://huggingface.co/settings/tokens. Choose the token type **Read**, or a
   fine-grained token with read access to the gated repositories only.
4. Give the token to the downloader:
    - **curl backend:** reads the token only from the `HF_TOKEN` environment variable. It passes
      the token to curl on standard input, so the token is never on the command line, and sends it
      only to huggingface.co, never to the CDN that the file downloads are redirected to.

      ```sh
      read -r HF_TOKEN < ~/.config/hf-token && export HF_TOKEN
      ```
    - **hf backend:** uses `HF_TOKEN` too, or the token that `hf auth login` stored in
      `~/.cache/huggingface/token`.

Keep the token file at mode 600. Never put the token in a script, an allowlist or a command line.

## Preparation

- **Install the tools.** You need curl, awk, sha256sum and the other usual tools. jq is optional;
  without it the downloader parses the answers with awk. For the hf backend, install the
  Hugging Face CLI:

  ```sh
  smi-download-package hf && smi-install-package hf
  ```
- **Choose a target directory.** By default the model goes to the models directory of the
  organization, `$(smi-hf-models-location)/OWNER/MODEL`. For ee/has that is
  `/var/opt/setmy.info/gintra/organizations/ee/has/operations/models/huggingface`, which you need
  write access to. For a first test, use a directory of your own with `-d`.
- **Mind the free space limit.** `-s` sets how much space (in GiB) must stay free after the
  download, 20 GiB by default. On a small disk give a lower value, as below.
- **Check the allowlist.** `smi-hf-allowlist-location` prints the allowlist that is used.
  The allowlist shipped with the toolset already trusts the `Qwen` organization. When you run the
  scripts from the source tree, pass the allowlist with
  `-a src/main/sh/ai/lib/smi-hf-allowlist.conf`, and put the scripts on the PATH:

  ```sh
  PATH="$PWD/src/main/sh/ai/bin:$PATH"
  ```

## 1. Dry run

The test model is `Qwen/Qwen2.5-0.5B-Instruct-GGUF`, quantization Q4_K_M: one file of about
470 MiB.

```sh
mkdir -p ~/models-test
smi-hf-dl -r Qwen/Qwen2.5-0.5B-Instruct-GGUF -t gguf -m q4_k_m -d ~/models-test -s 1 --dry-run
```

The dry run downloads nothing. It only reads the metadata, and it shows:

- `[OK]` with the allowlist rule that allows the model;
- `[WARN] ... is not pinned`, with the line that pins the commit it found;
- `[INFO] GET` for the files it would download: `qwen2.5-0.5b-instruct-q4_k_m.gguf`, `LICENSE`
  and `README.md`;
- `[SKIP]` for the other quantizations, and `[BLOCK]` for any code, pickle or archive file;
- the free space check.

## 2. Download

Run the same command without `--dry-run`. With the hf backend instead of curl, add `hf` as the
first argument:

```sh
smi-hf-dl -r Qwen/Qwen2.5-0.5B-Instruct-GGUF -t gguf -m q4_k_m -d ~/models-test -s 1
smi-hf-dl hf -r Qwen/Qwen2.5-0.5B-Instruct-GGUF -t gguf -m q4_k_m -d ~/models-test -s 1
```

The command prints the model directory, here
`~/models-test/Qwen/Qwen2.5-0.5B-Instruct-GGUF`.

- **Interrupted downloads:** if you break off the curl download with Ctrl-C, the next run resumes
  the `.part` file.
- **Repeated runs:** a second run skips the files that are already there and check out.
- **The other backend:** run it against the same directory; it checks the files the same way.

## 3. Check the result

```sh
cd ~/models-test/Qwen/Qwen2.5-0.5B-Instruct-GGUF
ls -l
sha256sum -c SMI_MANIFEST.sha256
cat SMI_PROVENANCE.txt
```

- **Files:** mode 644, and no `.part` file left.
- **Manifest:** `sha256sum -c` prints OK for every file.
- **Provenance:** it records the repository, the revision, the commit, `pin: any`, the backend,
  the allowlist rule and the time.

If llama.cpp is installed, a quick run of the model:

```sh
llama-cli -m qwen2.5-0.5b-instruct-q4_k_m.gguf -p "Say hello in Estonian." -n 32
```

## 4. Review and pin

After a review, pin the commit that was downloaded:

1. Copy the `repo ... reviewed <commit>` line from the `[WARN]` output, or take the commit from
   `SMI_PROVENANCE.txt`.
2. Add the line to the allowlist of the organization:

   ```sh
   mkdir -p "$(smi-organization-location ee has)/development/configuration"
   cp "$(smi-hf-allowlist-location)" "$(smi-organization-location ee has)/development/configuration/"
   ```

   and append the line to it:

   ```
   repo    Qwen/Qwen2.5-0.5B-Instruct-GGUF    reviewed    <commit>    reviewed YYYY-MM-DD
   ```

Then test the pin:

```sh
smi-hf-dl -r Qwen/Qwen2.5-0.5B-Instruct-GGUF -t gguf -m q4_k_m -d ~/models-test -s 1 --dry-run
```

- **Without `--rev`:** the dry run uses the pinned commit and says
  `[OK] Commit ... is pinned by line ...`.
- **When the provider pushes a new commit:** `--rev main` fails with exit 3 until you review the
  new commit and pin it too.

## 5. Policy checks

Each of these must fail, with nothing downloaded:

```sh
smi-hf-dl -r someone/unknown-model -d ~/models-test --dry-run; echo "exit $?"
smi-hf-dl -r 'Qwen/../x' -d ~/models-test --dry-run; echo "exit $?"
```

- **Unknown repository** (`someone/unknown-model`): exit 3, with the lines to add to the
  allowlist.
- **Path traversal** (`Qwen/../x`): exit 2.

Adding `--no-strict-org` to the first command is the trust override. It downloads the unknown
repository once, limited to `.safetensors`, `.gguf` and metadata, with a warning.

## 6. A larger model

`Qwen/Qwen2.5-0.5B-Instruct` is the same model as safetensors, about 1 GiB, with the config and
tokenizer files:

```sh
smi-hf-dl -r Qwen/Qwen2.5-0.5B-Instruct -t safetensors -d ~/models-test -s 1
```

## Offline QA

`src/main/sh/qa/test-smi-hf-dl.sh` tests the downloader without the network. It replaces curl
and hf with stand-ins.

```sh
sh src/main/sh/qa/test-smi-hf-dl.sh
```

## Cleanup

```sh
rm -r ~/models-test
```
