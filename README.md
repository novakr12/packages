# novakr12 Linux Packages

Signed APT (Debian/Ubuntu) and pacman (Arch) package repositories hosted on GitHub Pages for:

- `fletch`
- `reticle`
- `dropline`
- `diascope`
- `soundscape-desktop` & `soundscape-native`

## Debian / Ubuntu / Mint / Pop!_OS (APT)

```bash
curl -fsSL https://novakr12.github.io/packages/pubkey.gpg | sudo gpg --dearmor -o /usr/share/keyrings/novakr12.gpg
echo "deb [signed-by=/usr/share/keyrings/novakr12.gpg] https://novakr12.github.io/packages/apt stable main" | sudo tee /etc/apt/sources.list.d/novakr12.list
sudo apt update
sudo apt install fletch reticle dropline diascope soundscape-desktop
```

## Arch / CachyOS / EndeavourOS / Manjaro (pacman)

```bash
curl -fsSL https://novakr12.github.io/packages/pubkey.gpg | sudo pacman-key --add -
sudo pacman-key --lsign-key "$(curl -fsSL https://novakr12.github.io/packages/pubkey.gpg | gpg --show-keys --with-colons | awk -F: '$1 == "fpr" { print $10; exit }')"
printf '\n[novakr12]\nServer = https://novakr12.github.io/packages/arch/$arch\n' | sudo tee -a /etc/pacman.conf
sudo pacman -Syu fletch reticle dropline diascope soundscape-desktop
```

## One-time setup

1. Generate a GPG signing key:
   ```bash
   gpg --batch --passphrase '' --quick-generate-key "novakr12 Packages <novakr12@users.noreply.github.com>" rsa4096 sign never
   gpg --armor --export-secret-keys "novakr12@users.noreply.github.com"
   ```
2. Add the armored private key as GitHub repo secret `PKG_GPG_PRIVATE_KEY` on `novakr12/packages` (and `PKG_GPG_PASSPHRASE` if you set one).
3. Enable GitHub Pages on `novakr12/packages` with **Source: GitHub Actions**.
4. In each of the 5 app repos, set:
   - Repo variable `PACKAGES_REPO` = `novakr12/packages`
   - Repo secret `PACKAGES_DISPATCH_TOKEN` = a fine-grained PAT with `Contents: Read and write` on `novakr12/packages`.
5. Run **Actions -> Update APT & Arch repositories -> Run workflow** once to populate the initial repo.
