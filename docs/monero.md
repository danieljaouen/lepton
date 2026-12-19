---
title: Monero
order: 17
section: desktop
summary: A Monero (XMR) wallet in a window on the desktop: receive with a QR code, send with your password or a YubiKey's touch, keep the blocks on a drive of your own, and mine with the computer's spare time.
---

# Monero

The Monero window sends, receives and mines
[Monero](https://www.getmonero.org) (XMR), a digital currency whose
amounts and addresses aren't public. Open it from the Start menu or the
**Monero** icon on the
[classic desktop](desktop.html#the-classic-desktop), or from a terminal
window on the desktop:

```sh
monero
```

The wallet is Monero's own (`monero-wallet-rpc`) and the miner is
[XMRig](https://xmrig.com), from Alpine's packages. They're an app,
installed the first time (`sudo app install monero`, about 31 MB to
download, 78 MB installed): from the Start menu or the icon, a terminal
window does it and opens Monero; `monero` asks first. Both run as you.

## Your wallet

The first time, **Make a new wallet** asks for a name and a password,
and then shows **25 words**. Write them on paper, in order:

- the words *are* the wallet. With them you can restore it on any
  computer, with any Monero wallet program; without them, a lost
  computer is lost money. Nobody can recover them for you;
- anyone who sees them can take what's in the wallet, so don't
  photograph them or save them in a file.

The window asks for two of them, to be sure you have them. Settings
shows them again, for the password.

The password locks the wallet's file on this computer
(`~/Monero/wallets`). A forgotten password can't be reset, but the 25
words make the wallet again: **Restore from 25 words**. Say when the
wallet was made (a date, or a block height), and only the blocks since
then are read; without it, all of them since 2014, which takes many
hours.

**Lock** (Ctrl+L) closes the wallet, and stops the mining.

## Receiving

**Receive** shows an address to give to whoever pays you, as text
(**Copy**) and as a QR code for a phone. **New address** makes another:
give each payer their own, and they can't tell that they pay the same
person. All of them lead to the same wallet, and the old ones keep
working.

A payment shows in the list within a minute or so of being sent. It can
be sent on after 10 blocks, about 20 minutes.

## Sending

1. In **Send**, paste the address (Ctrl+V) and type the amount, or
   choose **Everything**.
2. **Review** makes the transaction, without sending it, and shows the
   address, the amount, and the network's fee.
3. Check the address against where you got it, then approve the payment
   with the wallet's password, or
   [with a touch of your YubiKey](#approving-with-a-yubikey).

A payment can't be taken back. If the connection fails just as one is
sent, the window says that it *may* have been sent, and doesn't try
again by itself: look in the list some minutes later before you do.

### Approving with a YubiKey

A [security key](security-keys.html) registered for logging in and `sudo`
(`sudo security-key add`) approves payments too. Plug it in, and the
review says "or touch your security key": a touch sends that payment.
The key is only asked once the review is on the screen, and stops being
asked when you cancel.

The touch takes the place of typing the password again in this window.
It doesn't protect the wallet's file: whoever has that and its password,
or the 25 words, can spend what's in it without the key.

## Mining

**Mine** has the computer work for Monero's network, through a pool that
shares what its miners find. Choose a pool and how many cores to use
(half of them, to begin with) and press **Start mining**; what you earn
is paid to this wallet. The window shows the speed, the shares the pool
accepted, and an estimate of what a day brings.

Don't expect much: a MacBook Pro with an M1 makes about 2,000 hashes a
second with 4 cores and 2,900 with all 8, which at December 2026's
difficulty is 0.0001 to 0.0002 XMR a day. A pool pays once you have
earned its least payment, which can take months or years; its website says how
much that is, and often lets you lower it (look your address up there).

- Mining runs at the lowest priority, so that other programs go first,
  but it does use power and make heat.
- On battery it pauses, until the charger is in (**On battery too**
  changes that).
- It stops when you close the window or lock the wallet; minimized, it
  goes on.
- The pool takes a fee (about 1%), and sees the wallet's main address
  and your IP address. XMRig mines 1% of the time for its authors.

`pool.hashvault.pro` and `pool.supportxmr.com` are offered; any other
pool can be typed, as `host:port`. The connection is encrypted, except
to port 3333.

Mine on computers that are yours, or whose owner agreed.

## The node

A wallet reads Monero's blocks from a **node**, and sends payments
through it. Two public ones are offered in **Node**, and any other
can be typed (`https://node.example.org:18081`). A public node sees your
IP address and when you send, but not your keys, your balance or your
addresses.

### Keeping the blocks yourself

The most private node is your own. It checks every block itself, and no
other computer is asked about your wallet. It keeps a copy of all the
blocks in a folder, such as one on an external drive:

1. Plug the drive in. It's mounted under `/media`
   ([Storage](storage.html)).
2. In **Node**, choose the drive (or type a folder), and press **Keep the
   blocks here**. They go in a folder named `monero` in it.

The first copy takes a day or more, depending on the drive and the
network; the window shows how far it is, and the public node is used
until then. After that, the wallet uses your node alone.

- **Pruned** keeps all that a wallet needs, about 100 GB. Every block
  whole takes up to 300 GB. A pruned copy can't be made whole later.
- The drive must be exFAT or ext4: the blocks are in one file, and FAT32
  (how most small USB sticks come) ends a file at 4 GB. An SSD is many
  times faster than a hard disk here.
- The node runs while the window is open, and goes on where it stopped
  the next time. **Stop it**, or close the window, and give it a few
  seconds, before you eject the drive: pulled out while it writes, the
  copy can be damaged.
- If the drive isn't plugged in when the window opens, the window says
  so, and uses the public node.
- A folder that has a node's blocks already (`~/.bitmonero`, say) can be
  chosen too.

To use a node on another computer of yours, type its address as a public
one.

The line at the bottom of the window says how far the wallet has read.
Until it's up to date, the balance isn't complete.

## Files

| File | What it holds |
|---|---|
| `~/Monero/wallets` | your wallets, encrypted with their passwords |
| `~/.config/lepton/monero.json` | the node, the folder of your own, the pool, the cores, and the wallet opened last |

Removing the app (`sudo app remove monero`) leaves both.
