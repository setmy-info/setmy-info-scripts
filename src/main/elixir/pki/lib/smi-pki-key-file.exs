# Writes a key into a new binary file (mode 0600, never overwrites) with the setmy.info
# Elixir cryptography library; input files are binary:
#   smi-pki-key-file.exs pepper|key|salt FILE [binary|hex]       32 random bytes
#   smi-pki-key-file.exs password-hmac PEPPER_FILE FILE           HMAC-SHA256(pepper, $USER_PASSWORD)
#   smi-pki-key-file.exs argon2id SECRET_FILE SALT_FILE FILE      Argon2id(secret, salt), 32 bytes
#   smi-pki-key-file.exs aes-256-gcm-encrypt KEY_FILE INPUT_FILE FILE [AAD]   envelope, random nonce inside
#   smi-pki-key-file.exs aes-256-gcm-decrypt KEY_FILE ENVELOPE_FILE FILE [AAD]
#   smi-pki-key-file.exs data-encrypt MASTER_KEY_FILE WRAPPED_DEK_SYS_FILE INPUT_FILE FILE
#       DEK = decrypt(master key, wrapped DEK, "dek_sys_v1"), FILE = encrypt(DEK, input, "data_v1"),
#       then INPUT_FILE is deleted. The DEK stays in memory only, it never touches the disk.
#   smi-pki-key-file.exs data-decrypt MASTER_KEY_FILE WRAPPED_DEK_SYS_FILE ENVELOPE_FILE FILE
#       DEK as above, FILE = decrypt(DEK, envelope, "data_v1"); the envelope is kept.
#   smi-pki-key-file.exs data-encrypt-dir MASTER_KEY_FILE WRAPPED_DEK_SYS_FILE INPUT_DIR OUTPUT_DIR
#       Every regular file INPUT_DIR/a/b.txt becomes OUTPUT_DIR/a/b.txt.enc, as data-encrypt does
#       (one DEK unwrap, "data_v1"), the directory structure is created; the input files are kept.
#       Prints every written file. OUTPUT_DIR must not be INPUT_DIR or inside it.
# Stdout is only the file name: Mix.install's download and build output is collected
# and shown, on stderr, only when the install fails.
# Local development: SMI_ELIXIR_SOURCE=/path/to/setmy.info-elixir uses that checkout's
# apps instead of the Hex packages, so nothing has to be published first.
{:ok, log} = StringIO.open("")
console = Process.group_leader()
Process.group_leader(self(), log)

try do
  case System.get_env("SMI_ELIXIR_SOURCE") do
    nil ->
      Mix.install([
        {:cryptography, "~> 1.4", hex: :setmy_info_cryptography},
        {:commons, "~> 1.4", hex: :setmy_info_commons}
      ])

    source ->
      Mix.install([
        {:cryptography, path: Path.join(source, "apps/cryptography")},
        {:commons, path: Path.join(source, "apps/commons")}
      ])
  end
rescue
  error ->
    Process.group_leader(self(), console)
    IO.write(:stderr, StringIO.flush(log))
    reraise error, __STACKTRACE__
after
  Process.group_leader(self(), console)
end

alias SetmyInfo.Commons.File.Operations
alias SetmyInfo.Cryptography

save = fn key, file -> Operations.create_file(file, key, mode: 0o600) end

# AAD of the wrapped DEK and of the data envelopes: decrypting needs the same text.
dek_sys_aad = "dek_sys_v1"
data_aad = "data_v1"

decrypt! = fn key, envelope, aad ->
  case Cryptography.aes_256_gcm_decrypt(key, envelope, aad) do
    {:ok, plaintext} -> plaintext
    :error -> raise "decryption failed: wrong key, wrong AAD or a damaged file"
  end
end

active_dek = fn master_key, wrapped_dek ->
  decrypt!.(File.read!(master_key), File.read!(wrapped_dek), dek_sys_aad)
end

defmodule SmiPkiDirectory do
  # Regular files under dir, recursively, sorted; symbolic links and special files are skipped.
  def regular_files(dir) do
    dir
    |> File.ls!()
    |> Enum.sort()
    |> Enum.flat_map(fn name ->
      path = Path.join(dir, name)

      case File.lstat!(path).type do
        :directory -> regular_files(path)
        :regular -> [path]
        _ -> []
      end
    end)
  end

  def inside?(path, root), do: path == root or String.starts_with?(path, root <> "/")
end

format = fn format -> [format: String.to_atom(List.first(format, "binary"))] end

result =
  case System.argv() do
    ["pepper", file | f] ->
      Cryptography.generate_pepper_file(file, format.(f))

    ["key", file | f] ->
      Cryptography.generate_key_file(file, format.(f))

    ["salt", file | f] ->
      Cryptography.generate_salt_file(file, format.(f))

    ["password-hmac", pepper, file] ->
      System.fetch_env!("USER_PASSWORD")
      |> Cryptography.password_hmac(File.read!(pepper))
      |> save.(file)

    ["argon2id", secret, salt, file] ->
      secret
      |> File.read!()
      |> Cryptography.argon2id_kdf(File.read!(salt))
      |> save.(file)

    ["aes-256-gcm-encrypt", key, input, file | aad] ->
      key
      |> File.read!()
      |> Cryptography.aes_256_gcm_encrypt(File.read!(input), List.first(aad, ""))
      |> save.(file)

    ["aes-256-gcm-decrypt", key, envelope, file | aad] ->
      {:ok, plaintext} =
        key
        |> File.read!()
        |> Cryptography.aes_256_gcm_decrypt(File.read!(envelope), List.first(aad, ""))

      save.(plaintext, file)

    ["data-encrypt", master_key, wrapped_dek, input, file] ->
      result =
        master_key
        |> active_dek.(wrapped_dek)
        |> Cryptography.aes_256_gcm_encrypt(File.read!(input), data_aad)
        |> save.(file)

      # Only after the envelope is fully written: create_file removes a partial file and
      # returns an error, then the input stays and the error ends the script below.
      with {:ok, _} <- result, do: File.rm!(input)
      result

    ["data-decrypt", master_key, wrapped_dek, envelope, file] ->
      master_key
      |> active_dek.(wrapped_dek)
      |> decrypt!.(File.read!(envelope), data_aad)
      |> save.(file)

    ["data-encrypt-dir", master_key, wrapped_dek, input_dir, output_dir] ->
      File.dir?(input_dir) || raise "#{input_dir} is not a directory"
      input_root = Path.expand(input_dir)
      output_root = Path.expand(output_dir)

      if SmiPkiDirectory.inside?(output_root, input_root),
        do: raise("#{output_dir} must not be #{input_dir} or inside it")

      # Files are listed before anything is written, the DEK is unwrapped once, in memory only.
      files = SmiPkiDirectory.regular_files(input_root)
      dek = active_dek.(master_key, wrapped_dek)

      Enum.each(files, fn path ->
        target = Path.join(output_root, Path.relative_to(path, input_root) <> ".enc")
        File.mkdir_p!(Path.dirname(target))

        {:ok, written} =
          dek
          |> Cryptography.aes_256_gcm_encrypt(File.read!(path), data_aad)
          |> save.(target)

        IO.puts(written)
      end)

      :ok
  end

case result do
  {:ok, file} -> IO.puts(file)
  :ok -> :ok
  {:error, reason} -> raise "failed: #{inspect(reason)}"
end
