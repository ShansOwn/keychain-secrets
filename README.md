# keychain-secrets

Keep secrets in the macOS Keychain and load them into environment variables **only when you need them**, with a single command: `secrets`.

```text
$ secrets set aws-dev AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
Value for AWS_ACCESS_KEY_ID:            # hidden prompt, nothing lands in shell history
Value for AWS_SECRET_ACCESS_KEY:

$ secrets run aws-dev aws s3 ls          # secrets exist only for this one command

$ secrets attach aws-dev                 # or load them into the current shell
+AWS_ACCESS_KEY_ID
+AWS_SECRET_ACCESS_KEY
$ secrets detach aws-dev
```

It is a single zsh file (about 100 lines) on top of the built-in `security` command. There is nothing to install besides the file itself.

## Why

- No secrets in `~/.zshrc`, plaintext `.env` files or shell history.
- Secrets are not exported in every terminal. You attach them when needed.
- They live in a **dedicated keychain** that locks itself after a timeout and on sleep, separate from your login keychain.
- Values are grouped into **profiles** (`github`, `aws-dev`, ...), so one command loads everything a tool needs.

## Requirements

- macOS and zsh (the macOS default shell)
- `security` and `xxd`, both of which ship with macOS

It is zsh-only for now. Bash support may be added later.

## Install

**1. Get the script.**

```bash
git clone https://github.com/OWNER/keychain-secrets.git ~/.local/share/keychain-secrets
```

Or download `secrets.zsh` and put it anywhere you like.

**2. Load the script in every shell.**

```bash
echo 'source ~/.local/share/keychain-secrets/secrets.zsh' >> ~/.zshrc
```

Adjust the path if you put the file elsewhere, then open a new terminal.

**3. Create the keychain (once).**

```bash
secrets init
```

It asks three things, and Enter accepts the default for the first two:

1. **Keychain path or name.** The default is `~/Library/Keychains/secrets.keychain-db`. A plain name such as `work` becomes `~/Library/Keychains/work.keychain-db`.
2. **Auto-lock time in minutes.** The default is 15. Enter `0` to lock only on sleep.
3. **A password for the new keychain.** Choose a strong, unique one.

**4. Check that it works.**

```bash
secrets set test DEMO_TOKEN           # enter any dummy value
secrets lock
secrets run test printenv DEMO_TOKEN  # should ask for the keychain password, then print the value
secrets rm test DEMO_TOKEN
```

## Commands

| Command | What it does |
|---|---|
| `secrets init` | Creates the keychain (once). Asks for its location and auto-lock time |
| `secrets set <profile>` | Asks for variable names and values until you enter an empty name |
| `secrets set <profile> VAR1 VAR2` | Asks for the value of each listed variable |
| `secrets ls` | Lists profiles |
| `secrets ls <profile>` | Lists the variable names in a profile |
| `secrets run <profile> <command...>` | Runs one command with the profile loaded (preferred) |
| `secrets attach <profile>` | Loads the profile into the current shell and prints `+VAR` for each variable |
| `secrets detach <profile>` | Unsets the profile's variables in the current shell |
| `secrets rm <profile> <VAR>` | Deletes one variable |
| `secrets backup [file]` | Saves the keychain and variable names into a `.tar.gz` (default: `~/secrets-backup-YYYY-MM-DD.tar.gz`) |
| `secrets restore <file>` | Puts a backup made by `secrets backup` back |
| `secrets lock` | Locks the keychain now |
| `secrets help` | Shows the command list |

`add`, `list` and `remove` are accepted as aliases for `set`, `ls` and `rm`.

`secret` (singular) works as a shortcut for `secrets`. If either name clashes with something on your machine, rename the two small functions at the bottom of `secrets.zsh`.

Setting a variable that already exists updates it.

### Prefer `run` over `attach`

`secrets run` loads the secrets in a subshell for a single command, so your shell stays clean. Use `attach` only for longer sessions. Everything you start from that shell inherits the variables, including build scripts and coding agents.

## Using a different keychain

By default, secrets go in their own keychain, `~/Library/Keychains/secrets.keychain-db`, and the list of variable names is kept in `~/.config/keychain-secrets/`. You can change both by setting these variables in `~/.zshrc` **before** the `source` line:

```bash
SECRETS_KEYCHAIN="$HOME/Library/Keychains/work.keychain-db"
SECRETS_DIR="$HOME/.config/keychain-secrets-work"
source ~/.local/share/keychain-secrets/secrets.zsh
```

Run `secrets init` to create a keychain that doesn't exist yet. If you enter a location other than the current one, `init` uses it right away in that shell and prints the lines to add to `~/.zshrc` so new shells use it too. It also picks a separate `SECRETS_DIR` for it.

- Set **both** variables together. The name list belongs to one keychain, so two keychains must not share a folder.
- To use your login keychain, set `SECRETS_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"`. This skips the extra password, but that keychain stays unlocked for your whole session, so you lose the auto-lock. `secrets lock` asks for confirmation before locking it.

## How it works

- Each value is one generic-password item in `secrets.keychain-db`, with service `env/<profile>` and account `<VAR>`.
- The names of your variables (never the values) are listed in `~/.config/keychain-secrets/<profile>`, so a profile knows what to load.
- When you add a value, it is read with a hidden prompt and passed to `security -i` over stdin, hex-encoded. It never appears on a command line, so it is not visible in `ps` or in shell history.

## Security model

This tool reduces *accidental* exposure. It is not a defense against malware.

**What it protects against**

- Secrets in shell history, dotfiles and plaintext files on disk
- Secrets sitting in the environment of every terminal and process
- Keeping the keychain unlocked all day (it locks on sleep and after the timeout)

**What it does not protect against**

- **Anything running as you while the keychain is unlocked.** Scripts, build tools and agents you start can read the secrets without a prompt. Run `secrets lock` before leaving untrusted code running.
- **Variables you attached.** `secrets lock` does not clear variables already exported. Use `secrets detach` or close the shell.
- **Offline guessing against a copied keychain file.** File-based keychains are not hard to attack if the file leaks, so use a long, unique keychain password.
- **A compromised Mac.**

The file-based keychain is a legacy Apple implementation. It still works, but Apple has been steering developers toward the data protection keychain. If you need stronger guarantees, consider a password manager with a CLI, such as 1Password's `op run`.

## Limitations

- Values must be single-line ASCII, up to about 1,000 characters. `security -i` has a 4096-byte line limit and the value is hex-encoded. Keep PEM keys in files, or base64-encode them.
- Profile names may contain letters, digits, `_` and `-`. Variable names must be valid shell identifiers.
- `secrets run` runs programs, scripts and shell functions, but not aliases.
- `secrets detach` unsets the variables. It does not restore values they had before `attach`.
- Over SSH, unlock the keychain first with `security unlock-keychain ~/Library/Keychains/secrets.keychain-db`.

## Backup and restore

```bash
secrets backup                            # ~/secrets-backup-YYYY-MM-DD.tar.gz
secrets backup ~/Documents/work.tar.gz    # your own name
secrets backup ~/Documents                # an existing folder: default name, inside it
```

A relative name is relative to your current folder, and `.tar.gz` is added if you leave it off. The backup always follows `SECRETS_KEYCHAIN` and `SECRETS_DIR`, so it covers whatever keychain you currently use. The archive is readable only by you. It contains a copy of the keychain file, the lists of variable names, and a small `manifest.txt` with the original locations. Making a backup works whether the keychain is locked or not, and never asks for its password. It asks before overwriting an existing file, and it refuses to back up your login keychain, which holds all your passwords.

Restore:

```bash
secrets restore ~/secrets-backup-YYYY-MM-DD.tar.gz
```

It restores into whatever `SECRETS_KEYCHAIN` and `SECRETS_DIR` currently point to: the defaults, or the values you set in `~/.zshrc`. To restore somewhere else, set those two variables first. The command:

1. Checks the archive and refuses anything unusual: not a `keychain-secrets` backup, file names that point outside the backup, links, or invalid variable names.
2. Shows when the backup was made, what it contains, and where it will go.
3. If a keychain is already there, asks before replacing it, then saves the current one to `~/secrets-before-restore-<date-time>.tar.gz` first and locks it.
4. Replaces the keychain and the variable lists.

It will not restore into your login keychain. The archive is a plain `.tar.gz` with `keychain/`, `index/` and `manifest.txt` in it, so you can also unpack it by hand.

- You need the keychain password that was in effect when you made the backup. If you forget it, assume the secrets are unrecoverable.
- The secrets stay encrypted inside the archive, but the variable names are readable. Anyone with a copy can try guessing the password offline, so use a long, unique one and keep backups somewhere you trust.
- Try a restore on a spare folder before you rely on a backup. Custom file-based keychains like this one are not affected by the macOS 26.4 change that stops copied *login* keychains from unlocking, but check on your own Mac.

## Uninstall

```bash
security delete-keychain "$HOME/Library/Keychains/secrets.keychain-db"
rm -rf ~/.config/keychain-secrets
```

Then remove the `source` line from `~/.zshrc`.

## Alternatives

Similar tools already exist. Depending on what you want, one of them may suit you better:

- [envchain](https://github.com/sorah/envchain) stores variables in the macOS Keychain (or the Linux secret service) and sets them only when you call it. It is available through Homebrew.
- [kenv](https://github.com/thatfool/kenv) keeps environment variables in the login keychain and supports Touch ID.
- [macrun](https://docs.rs/macrun) injects Keychain secrets into a child process when you run a command.
- [keyser](https://github.com/raiderrobert/keyser) is a Rust port of envchain.
- A password manager with a CLI, such as 1Password's `op run`, if you want something that works across machines.

What this project does differently: it is a single zsh file with no build step or binary, `secrets attach` loads a profile into your *current* shell, and it uses its own keychain that locks on sleep and after a timeout.

## License

[MIT](LICENSE)