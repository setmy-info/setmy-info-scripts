# Generates a 32 byte secret into a new file (mode 0600, never overwrites) with the
# setmy.info Elixir cryptography library: smi-pki-key-file.exs pepper|master-key|salt FILE [binary|hex]
Mix.install([{:cryptography, "~> 1.1", hex: :setmy_info_cryptography}])

[kind, file | format] = System.argv()
opts = [format: String.to_atom(List.first(format, "binary"))]

{:ok, file} =
  case kind do
    "pepper" -> SetmyInfo.Cryptography.generate_pepper_file(file, opts)
    "master-key" -> SetmyInfo.Cryptography.generate_master_key_file(file, opts)
    "salt" -> SetmyInfo.Cryptography.generate_key_file(file, opts)
  end

IO.puts(file)
