# Writes a key into a new binary file (mode 0600, never overwrites) with the setmy.info
# Elixir cryptography library; input files are binary:
#   smi-pki-key-file.exs pepper|key|salt FILE [binary|hex]       32 random bytes
#   smi-pki-key-file.exs password-hmac PEPPER_FILE FILE           HMAC-SHA256(pepper, $USER_PASSWORD)
#   smi-pki-key-file.exs argon2id SECRET_FILE SALT_FILE FILE      Argon2id(secret, salt), 32 bytes
#   smi-pki-key-file.exs aes-256-gcm-encrypt KEY_FILE INPUT_FILE FILE [AAD]   envelope, random nonce inside
#   smi-pki-key-file.exs aes-256-gcm-decrypt KEY_FILE ENVELOPE_FILE FILE [AAD]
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

format = fn format -> [format: String.to_atom(List.first(format, "binary"))] end

{:ok, file} =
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
  end

IO.puts(file)
