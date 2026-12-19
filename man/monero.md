## DESCRIPTION

Open the Monero window on the desktop: a wallet for Monero (XMR), which
sends, receives, and is paid what the computer mines.

The first time, make a wallet (a name and a password), and write down
the 25 words it shows: they restore the wallet anywhere, and nobody can
recover it without them. Or restore one from its words.

**Wallet** lists what came and went; **Receive** shows an address, also
as a QR code; **Send** makes a payment and shows its address, amount and
fee, and sends it once you type the wallet's password, or touch a
security key registered for logging in (security-key(1)). A payment
can't be taken back.

**Mine** mines at a pool, with the cores you choose, at the lowest
priority; it pauses on battery unless told otherwise, and stops when the
window closes or the wallet is locked. A laptop earns very little. The
pool takes about 1%, and XMRig, the miner, mines 1% of the time for its
authors.

**Node** has the node the wallet reads the blocks from: a public one, or
your own, which keeps all the blocks in a folder you choose, such as one
on an external drive (exFAT or ext4; about 100 GB pruned, up to 300 GB
whole). Yours runs while the window is open; stop it before you eject
its drive. **Settings** shows the 25 words again.

Tab goes to the next field, Return does what the first button says, Esc
cancels, Ctrl+V pastes, Ctrl+L locks the wallet and Ctrl+W closes the
window.

The wallet and the miner are the `monero` app: `monero` offers to install
it the first time (`sudo app install monero`). They run as you. The
window needs the desktop (`photon` or `classic`); the classic desktop's
Start menu and its **Monero** icon open it too.

## EXAMPLES

    monero

## FILES

- `~/Monero/wallets`: the wallets, encrypted with their passwords.
- `~/.config/lepton/monero.json`: the node, the pool, the cores to mine
  with, and the wallet opened last.

## EXIT STATUS

0 if the window opened. 1 if the desktop isn't running or the app isn't
installed. 2 for an argument.

## SEE ALSO

security-key(1), vault(1), app(1), https://trylepton.app/docs/monero.html
