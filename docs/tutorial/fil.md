---
title: Tutorial
summary: Isang guided tour ng Lepton, mula sa unang boot hanggang sa shell, sa editor, sa mga USB device, sa tunog, sa Bluetooth, sa mga upgrade, sa Firefox at, sa huli, sa desktop.
lang: fil
name: Filipino
toc: Sa pahinang ito
---

# Tutorial

Dadalhin ka ng tour na ito sa Lepton nang paisa-isang hakbang, mula sa pag-download nito hanggang sa mga USB drive, tunog, Bluetooth, pag-upgrade sa bagong release, Firefox at, bilang huling hakbang, ang desktop. Bawat aralin ay may mga command na puwede mong subukan. I-type ang mga ito nang eksakto, saka sundan ang link papunta sa buong gabay.

Ang mga linyang nagsisimula sa `#` sa mga halimbawa ay mga comment: hindi mo ito tina-type. Sa loob ng Lepton, inililista ng `help` ang bawat command at ipinapakita ng `man COMMAND` ang manual page nito (nasa [site](man.html) din ang mga ito). May mas maikling tour din na puwede mong gawin sa loob mismo ng OS: `lepton-tutorial` ([ang mga aralin nito](lepton-tutorial.html)).

## 1. Patakbuhin ang Lepton

Tumatakbo ang Lepton sa isang virtual machine sa iyong Mac (ginawa ito para sa Apple silicon at iba pang 64-bit na ARM machine).

1. I-download ang ISO mula sa [home page](../#download).
2. Sa [UTM](https://mac.getutm.app/), gumawa ng bagong VM: **Virtualize → Linux**, piliin ang ISO bilang boot image, at bigyan ito ng 2 GB na memory o higit pa (4 GB para sa Firefox).
3. I-start ito. Pagkalipas ng ilang segundo, nasa prompt ka na, naka-log in bilang `root`.

```sh
neofetch            # kung ano ang pinapatakbo mo
uname -a
ls /
```

Ito ang **live** na system: buong-buo itong tumatakbo sa memory, kaya mawawala ang lahat ng ginawa mo kapag huminto ito. Sa susunod na aralin, mapapanatili mo ito.

Higit pa: [Pagsisimula](getting-started.html).

## 2. I-install ito sa isang disk

1. Ihinto ang VM at magdagdag ng disk: **Drives → New → VirtIO**, 4 GB o higit pa.
2. I-start ang VM at patakbuhin ang:

   ```sh
   lepton-install
   ```

   Kumpirmahin ang disk, saka gawin ang iyong account: isang user name at password. (Kung may ibang system na ang disk, mananatili ang mga ito: sa halip, mag-aalok ang Lepton ng bakanteng partition o libreng espasyo.)
3. Patakbuhin ang `poweroff`, i-eject ang ISO (**CD/DVD → Clear**) at i-start muli ang VM.
4. Mag-log in gamit ang iyong user name at password.

May dalawang partition na ngayon ang disk: ang `LEPTON-OS`, na siyang Lepton mismo, at ang `LEPTON-DATA`, na naglalaman ng iyong home, mga app at mga setting. Ang una lang ang pinapalitan ng bagong release (aralin 17).

Higit pa: [I-install sa isang disk](getting-started.html#install-to-a-disk).

## 3. Ang shell

Nasa `lsh` ka, ang shell ng Lepton. Gumagana ito tulad ng zsh o bash, may line editing, history, completion at starship prompt.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # mga pipe
sleep 30 &                  # isang background job
jobs
history | tail
```

Pindutin ang **Tab** para kumpletuhin ang mga command at pangalan ng file, ang **↑** para sa history, at ang **C-r** para maghanap dito (gaya ng fzf: i-type ang ilang bahagi ng command, at ibabalik ito ng Enter). Galing sa iyong `~/.zshrc` ang iyong mga alias.

Higit pa: [Ang shell](shell.html).

## 4. Mga file at ang editor

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # ang editor
```

Ang `le` ay isang editor na istilong Spacemacs: magsisimula ka sa normal mode. Pindutin ang `o` para magbukas ng bagong linya sa ibaba, mag-type ng kahit ano, pindutin ang **Esc**, saka ang `:wq` para mag-save at lumabas (o ang **SPC f s** para mag-save lang). Sinisimulan din ito ng `vi`, `vim` at `emacs`.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Higit pa: [Ang editor](editor.html).

## 5. Higit pa sa editor

Ginagawa ng `le` ang ginagawa ng Vim, at ilan sa mga ginagawa ng Spacemacs:

- **Mga macro**: nagre-record ang `qa`, humihinto ang `q`, nagpe-play ang `@a` (kusang humihinto ang `100@a` sa huling linya). Naka-save ang mga ito: mayroon din nito ang susunod na `le`.
- **Pagpili ng block**: pumipili ng mga column ang `C-v`; nagta-type ang `I` o `A` sa bawat linya nang sabay-sabay, at nagka-cut at nagpe-paste ng mga block ang `d`, `y`, `p`.
- **Mga register**: kinokopya ng `"ayy` sa register a, at ipinapaste ito ng `"ap`.
- **Mga mark**: minamarkahan ng `ma` ang lugar, at bumabalik doon ang `'a`.
- **Palitan kahit saan**: `:%s/old/new/g` sa file; `SPC p R` sa buong project, na nagtatanong sa bawat match (`y`, `n`, `!` para sa lahat); sine-save ng `SPC f S` ang bawat binagong file.
- **Mouse at paste**: mag-click para lumipat, mag-drag para pumili, at nag-i-scroll ang wheel; eksaktong ipinapaste ng Ctrl+Shift+V ang kinopya mo.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # saka subukan: gg C-v jj I# Esc
```

Higit pa: [Pag-edit sa le](editing.html).

## 6. tmux

Hinahati ng `tmux` ang iyong screen sa mga window at pane, gamit ang iyong `~/.tmux.conf`. Ang prefix ay **C-t**.

```sh
tmux
```

Saka subukan ang **C-t c** (bagong window: hihingi ito ng pangalan), **C-t n** (ang kasunod na window), **C-t v** at **C-t s** (hatiin ang pane nang magkatabi, o itaas at ibaba), at **C-t d** para mag-detach. Ibinabalik ito ng `tmux attach`.

Higit pa: [tmux](tmux.html).

## 7. Ang network at Wi-Fi

Kusang gumagana ang network ng VM.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # isang text web browser
```

Kapag may USB Wi-Fi adapter na ipinasa sa VM (sa **USB** menu ng UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # hihingin nito ang passphrase
wifi
```

Higit pa: [Networking](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub at SSH

```sh
ssh-keygen                      # ang iyong key, ~/.ssh/id_ed25519
gh auth login                   # isang GitHub token
gh ssh-key add                  # i-upload ang iyong key
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

Gamit ang parehong key, nakakapag-log in ang `ssh you@server` sa sarili mong mga machine.

Higit pa: [git at GitHub](git.html), [SSH](ssh.html).

## 9. Elixir at mga package

Nakasulat sa Elixir ang mga command ng Lepton, at puwede kang sumulat ng sarili mo.

```sh
iex                                           # Elixir, interactive (C-d o exit para lumabas)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Higit pa: [Elixir](elixir.html), [Mga package](packages.html).

## 10. Mga service

Pinapanatiling tumatakbo ng `svc` ang mga program sa background at sinisimulan ang mga ito sa pag-boot.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c para huminto sa pagsubaybay
sudo svc stop clock
```

Higit pa: [Mga service](services.html).

## 11. Mga user at sudo

Nagpapatakbo ang iyong account ng mga administrative command gamit ang `sudo`, na humihingi ng iyong password.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # isa pang account, na puwedeng gumamit ng sudo
sudo passwd sam
```

Higit pa: [Mga user at sudo](users.html).

## 12. Mga USB device, drive at SD card

Isaksak ang mga device sa Mac at ipasa ang mga ito sa VM mula sa **USB** menu ng UTM. Gumagana agad ang mga hub, keyboard at mouse sa sandaling lumabas ang mga ito.

```sh
usb                         # ang mga USB device, bilang puno ng mga hub at port
input                       # mga keyboard, mouse, tablet
```

Mina-mount ang USB stick o SD card sa ilalim ng `/media` sa loob ng isa o dalawang segundo, at nagkakaroon ito ng icon sa desktop (aralin 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # saka ito hugutin
```

Higit pa: [Mga USB device](usb.html), [Mga drive at SD card](storage.html).

## 13. Mas maraming display

Bigyan ang VM ng pangalawang display (sa UTM: magdagdag ng **Display** na ang card ay `virtio-gpu-pci`, hindi `virtio-ramfb`; tingnan ang [mga display](displays.html)). Sinasaklaw ng desktop ang dalawa. Doon, sa isang terminal window, inililista ng `photon display` ang mga ito, ipinapakita ng `photon display mirror` ang parehong larawan sa dalawa, at ginagawa silang iisang desktop muli ng `photon display extend`. Inililipat ng **Alt+Shift+Right** ang isang window sa susunod na display. Kung masyadong malaki ang hitsura ng mga bagay sa isa, pinapaliit sila ng `photon display scale 75 2` sa display 2, at ibinabalik sila ng `photon display scale 100 2`.

Higit pa: [Higit sa isang display](displays.html).

## 14. Tunog

Bigyan ang VM ng sound device (sa UTM: **Sound**), saka:

```sh
sound test                  # tatlong nota
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Sa desktop, gumagana ang mga volume key, at nagbubukas ng volume control ang speaker sa taskbar.

Higit pa: [Tunog](sound.html).

## 15. Bluetooth

Kapag may USB Bluetooth adapter na ipinasa sa VM, ilagay sa pairing mode ang isang keyboard, mouse o headphones, saka:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # ayon sa pangalan o address
bluetooth
```

Sa unang pagkakataon, ini-install nito ang suporta sa Bluetooth (mga 8 MB). Kapag nagpe-pair ng keyboard, may lalabas na numero: i-type ito sa Bluetooth keyboard at pindutin ang Enter. Sa mga naka-pair na headphones na tutugtog ang tunog.

Sa desktop, ganoon din ang ginagawa ng simbolo ng Bluetooth sa taskbar.

Higit pa: [Bluetooth](bluetooth.html).

## 16. Ang iyong mga dotfile

Binabasa ng Lepton ang mga totoong configuration file: ang iyong `~/.zshrc`, `~/.spacemacs`, `~/.tmux.conf`, starship prompt at `~/.gitconfig`.

```sh
keys                        # bawat key binding na na-load
keys tmux
```

Higit pa: [Ang iyong mga dotfile, inilalapat](dotfiles.html).

## 17. Mag-upgrade sa bagong release

Kapag may lumabas na bagong release:

1. I-download ang bagong ISO at piliin ito para sa **CD/DVD** drive ng VM.
2. I-start ang VM, mag-log in, at patakbuhin ang `sudo lepton-install`. Hahanapin nito ang iyong Lepton at ia-upgrade ito.
3. Patakbuhin ang `sudo poweroff`, i-eject ang ISO at i-start ang VM.

Ang `LEPTON-OS` lang ang pinapalitan: mananatili ang iyong mga file, app, account at setting. Puwede ka ring mag-upgrade mula sa loob ng Lepton gamit ang na-download na ISO: `sudo lepton-install --iso lepton.iso`, saka `sudo reboot`.

Higit pa: [Pag-update ng Lepton](updating.html).

## 18. Firefox

Tumatakbo ang Firefox sa desktop. I-install na ito ngayon (mga 277 MB), para handa na ito pagdating mo roon:

```sh
sudo app install firefox
```

Bigyan ang VM ng 4 GB na memory para dito. Nagpe-play din ito ng video at tunog.

Higit pa: [Firefox](firefox.html), [iba pang app](apps.html).

## 19. Ang desktop

Ang huling hakbang: ang graphical desktop ng Lepton, na may taskbar, mga icon at Start menu. Pagdating mo roon:

- I-double-click ang **Terminal** sa desktop, o pindutin ang **Alt+Return**. Gumagana sa mga window nito ang bawat command ng tour na ito.
- I-double-click ang **Firefox**, o patakbuhin ang `firefox https://trylepton.app` sa isang terminal window.
- I-drag ang mga window gamit ang kanilang title bar; nagpapalipat-lipat sa kanila ang **Alt+Tab**.
- Nasa **Start** (o **C-Esc**) ang mga app. Nasa taskbar, katabi ng orasan, ang volume, at ang Wi-Fi at Bluetooth kapag may hardware para sa mga ito.
- Nagse-save ang **Print** ng screenshot sa `~/Pictures` (**Super+Shift+3** sa Mac keyboard), at ganoon din ang `screenshot` sa isang terminal window.
- Ibinabalik ka ng **Exit Desktop** sa Start menu sa console (ganoon din ang **C-Alt-Backspace**); doon, pinapatay ng `sudo poweroff` ang Lepton.

Nasa [Ang desktop](desktop.html) ang buong gabay, pati ang mas simpleng itsura, ang `photon`. Ngayon, simulan ang desktop mula sa window ng VM (hindi sa isang SSH session):

```sh
classic
```

## Saan susunod

- [Mga command](commands.html): bawat command at ang mga option nito.
- [Mga key binding](keybindings.html): ng editor, ng tmux at ng shell.
- [Mga limitasyon](limitations.html): ang hindi pa kayang gawin ng Lepton.
