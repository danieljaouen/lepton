---
title: Tutorial
summary: Een rondleiding door Lepton, van de eerste keer opstarten tot de shell, de editor, USB-apparaten, geluid, Bluetooth, upgrades, Firefox en, als laatste, het bureaublad.
lang: nl
name: Nederlands
toc: Op deze pagina
---

# Tutorial

Deze rondleiding neemt je stap voor stap mee door Lepton, van het
downloaden tot USB-sticks, geluid, Bluetooth, upgraden naar een nieuwe
release, Firefox en, als laatste stap, het bureaublad. Elke les heeft
commando's om uit te proberen. Typ ze zoals ze er staan en volg daarna
de link naar de volledige handleiding.

Regels die in de voorbeelden met `#` beginnen zijn commentaar: die typ
je niet. In Lepton toont `help` alle commando's en `man COMMAND` de
handleiding van een commando (die staan ook [op de site](man.html)). Er
is ook een kortere rondleiding die je in het besturingssysteem zelf kunt
volgen: `lepton-tutorial` ([de lessen](lepton-tutorial.html)).

## 1. Lepton starten

Lepton draait in een virtuele machine op je Mac (het is gemaakt voor
Apple silicon en andere 64-bit ARM-machines).

1. Download de ISO van de [startpagina](../#download).
2. Maak in [UTM](https://mac.getutm.app/) een nieuwe VM: **Virtualize →
   Linux**, kies de ISO als opstartimage en geef de VM 2 GB geheugen of
   meer (4 GB voor Firefox).
3. Start de VM. Na een paar seconden zie je een prompt en ben je
   ingelogd als `root`.

```sh
neofetch            # wat je draait
uname -a
ls /
```

Dit is het **live** systeem: het draait volledig in het geheugen, dus
alles wat je doet is weg zodra het stopt. In de volgende les blijft het
bewaard.

Meer: [Aan de slag](getting-started.html).

## 2. Installeren op een schijf

1. Stop de VM en voeg een schijf toe: **Drives → New → VirtIO**, 4 GB of
   meer.
2. Start de VM en voer uit:

   ```sh
   lepton-install
   ```

   Bevestig de schijf en maak daarna je account aan: een gebruikersnaam
   en een wachtwoord. (Staan er al andere systemen op de schijf, dan
   blijven die staan: Lepton biedt dan een lege partitie of vrije ruimte
   aan.)
3. `poweroff`, werp de ISO uit (**CD/DVD → Clear**) en start de VM
   opnieuw.
4. Log in met je gebruikersnaam en wachtwoord.

De schijf heeft nu twee partities: `LEPTON-OS`, dat is Lepton zelf, en
`LEPTON-DATA`, met je thuismap, je apps en je instellingen. Een nieuwe
release vervangt alleen de eerste (les 17).

Meer: [Installeren op een schijf](getting-started.html#install-to-a-disk).

## 3. De shell

Je zit in `lsh`, de shell van Lepton. Die werkt zoals zsh of bash, met
regelbewerking, geschiedenis, aanvulling en een starship-prompt.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # pipes
sleep 30 &                  # een achtergrondtaak
jobs
history | tail
```

Druk op **Tab** om commando's en bestandsnamen aan te vullen, op **↑**
voor de geschiedenis en op **C-r** om erin te zoeken (zoals fzf: typ
delen van een commando, Enter haalt het terug). Je aliassen komen uit je
`~/.zshrc`.

Meer: [De shell](shell.html).

## 4. Bestanden en de editor

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # de editor
```

`le` is een editor in de stijl van Spacemacs: je begint in de normale
modus. Druk op `o` om een regel eronder te openen, typ iets, druk op
**Esc** en daarna `:wq` om op te slaan en af te sluiten (of **SPC f s**
om op te slaan). `vi`, `vim` en `emacs` starten hem ook.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Meer: [De editor](editor.html).

## 5. Meer van de editor

`le` doet wat Vim doet, en een paar dingen die Spacemacs doet:

- **Macro's**: `qa` neemt op, `q` stopt, `@a` speelt af (`100@a` stopt
  vanzelf bij de laatste regel). Ze worden bewaard: de volgende `le`
  heeft ze ook.
- **Visual block**: `C-v` selecteert kolommen; met `I` of `A` typ je op
  alle regels tegelijk, `d`, `y`, `p` knippen en plakken blokken.
- **Registers**: `"ayy` kopieert naar register a, `"ap` plakt het.
- **Markeringen**: `ma` markeert de plek, `'a` gaat ernaar terug.
- **Overal vervangen**: `:%s/old/new/g` in het bestand; `SPC p R` in het
  hele project, met een vraag bij elke treffer (`y`, `n`, `!` voor
  alles); `SPC f S` slaat alle gewijzigde bestanden op.
- **Muis en plakken**: klik om te verplaatsen, sleep om te selecteren,
  het wieltje scrolt; Ctrl+Shift+V plakt precies wat je hebt gekopieerd.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # probeer daarna: gg C-v jj I# Esc
```

Meer: [Bewerken in le](editing.html).

## 6. tmux

`tmux` verdeelt je scherm in vensters en panelen, met je
`~/.tmux.conf`. Het prefix is **C-t**.

```sh
tmux
```

Probeer daarna **C-t c** (een nieuw venster: het vraagt om een naam),
**C-t n** (het volgende), **C-t v** en **C-t s** (het paneel naast
elkaar of boven elkaar splitsen) en **C-t d** om los te koppelen.
`tmux attach` haalt het terug.

Meer: [tmux](tmux.html).

## 7. Het netwerk en Wi-Fi

Het netwerk van de VM werkt vanzelf.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # een tekstwebbrowser
```

Met een USB-Wi-Fi-adapter die aan de VM is doorgegeven (het **USB**-menu
van UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # vraagt om het wachtwoord
wifi
```

Meer: [Netwerken](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub en SSH

```sh
ssh-keygen                      # je sleutel, ~/.ssh/id_ed25519
gh auth login                   # een GitHub-token
gh ssh-key add                  # je sleutel uploaden
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` logt met dezelfde sleutel in op je eigen machines.

Meer: [git en GitHub](git.html), [SSH](ssh.html).

## 9. Elixir en pakketten

De commando's van Lepton zijn geschreven in Elixir, en je kunt er zelf
ook schrijven.

```sh
iex                                           # Elixir, interactief (C-d of exit om te stoppen)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Meer: [Elixir](elixir.html), [Pakketten](packages.html).

## 10. Services

`svc` houdt programma's op de achtergrond draaiende en start ze bij het
opstarten.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c om te stoppen met volgen
sudo svc stop clock
```

Meer: [Services](services.html).

## 11. Gebruikers en sudo

Je account voert beheerderscommando's uit met `sudo`, dat om je
wachtwoord vraagt.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # nog een account, dat sudo mag gebruiken
sudo passwd sam
```

Meer: [Gebruikers en sudo](users.html).

## 12. USB-apparaten, schijven en SD-kaarten

Sluit apparaten aan op de Mac en geef ze door aan de VM via het
**USB**-menu van UTM. Hubs, toetsenborden en muizen werken zodra ze
verschijnen.

```sh
usb                         # de USB-apparaten, als boom van hubs en poorten
input                       # toetsenborden, muizen, tekentablets
```

Een USB-stick of SD-kaart wordt binnen een seconde of twee gekoppeld
onder `/media` en krijgt een pictogram op het bureaublad (les 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # haal hem daarna los
```

Meer: [USB-apparaten](usb.html), [Schijven en SD-kaarten](storage.html).

## 13. Meer beeldschermen

Geef de VM een tweede beeldscherm (UTM: voeg een **Display** toe met
als kaart `virtio-gpu-pci`, niet `virtio-ramfb`; zie
[beeldschermen](displays.html)). Het bureaublad loopt dan over beide
door. Daar toont `photon display` in een terminalvenster de
beeldschermen, `photon display mirror` laat op beide hetzelfde beeld
zien en `photon display extend` maakt er weer één bureaublad van.
**Alt+Shift+Right** verplaatst een venster naar het volgende
beeldscherm. Ziet alles er op één scherm te groot uit, dan maakt
`photon display scale 75 2` het kleiner op beeldscherm 2, en
`photon display scale 100 2` zet het terug.

Meer: [Meer dan één beeldscherm](displays.html).

## 14. Geluid

Geef de VM een geluidsapparaat (UTM: **Sound**) en daarna:

```sh
sound test                  # drie tonen
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Op het bureaublad werken de volumetoetsen, en de luidspreker in de
taakbalk opent een volumeregeling.

Meer: [Geluid](sound.html).

## 15. Bluetooth

Met een USB-Bluetooth-adapter die aan de VM is doorgegeven zet je een
toetsenbord, muis of koptelefoon in koppelmodus, en daarna:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # op naam of adres
bluetooth
```

De eerste keer installeert dit Bluetooth-ondersteuning (ongeveer 8 MB).
Bij het koppelen van een toetsenbord verschijnt een getal: typ het op
het Bluetooth-toetsenbord en druk op Enter. Een gekoppelde koptelefoon
wordt de plek waar het geluid afspeelt.

Op het bureaublad doet de Bluetooth-rune in de taakbalk hetzelfde.

Meer: [Bluetooth](bluetooth.html).

## 16. Je dotfiles

Lepton leest echte configuratiebestanden: je `~/.zshrc`, `~/.spacemacs`,
`~/.tmux.conf`, starship-prompt en `~/.gitconfig`.

```sh
keys                        # alle sneltoetsen die zijn geladen
keys tmux
```

Meer: [Je dotfiles, toegepast](dotfiles.html).

## 17. Upgraden naar een nieuwe release

Als er een nieuwe release uitkomt:

1. Download de nieuwe ISO en kies hem voor het **CD/DVD**-station van de
   VM.
2. Start de VM, log in en voer `sudo lepton-install` uit. Het vindt je
   Lepton en upgradet het.
3. `sudo poweroff`, werp de ISO uit en start de VM.

Alleen `LEPTON-OS` wordt vervangen: je bestanden, apps, accounts en
instellingen blijven. Je kunt ook vanuit Lepton upgraden met een
gedownloade ISO: `sudo lepton-install --iso lepton.iso`, daarna
`sudo reboot`.

Meer: [Lepton bijwerken](updating.html).

## 18. Firefox

Firefox draait op het bureaublad. Installeer het nu (ongeveer 277 MB),
zodat het klaarstaat als je daar aankomt:

```sh
sudo app install firefox
```

Geef de VM er 4 GB geheugen voor. Het speelt ook video en geluid af.

Meer: [Firefox](firefox.html), [andere apps](apps.html).

## 19. Het bureaublad

De laatste stap: het grafische bureaublad van Lepton, met een taakbalk,
pictogrammen en een Start-menu. Zodra je daar bent:

- Dubbelklik op **Terminal** op het bureaublad, of druk op
  **Alt+Return**. Elk commando uit deze rondleiding werkt in de vensters
  ervan.
- Dubbelklik op **Firefox**, of voer `firefox https://trylepton.app` uit
  in een terminalvenster.
- Sleep vensters aan hun titelbalk; **Alt+Tab** wisselt tussen ze.
- **Start** (of **C-Esc**) bevat de apps. De taakbalk heeft naast de
  klok het volume, en Wi-Fi en Bluetooth als de hardware ervoor er is.
- **Print** slaat een schermafbeelding op in `~/Pictures`
  (**Super+Shift+3** op een Mac-toetsenbord), en `screenshot` in een
  terminalvenster doet dat ook.
- **Exit Desktop** in het Start-menu gaat terug naar de console
  (**C-Alt-Backspace** ook); `sudo poweroff` zet Lepton daar uit.

[Het bureaublad](desktop.html) heeft de volledige handleiding, en de
eenvoudigere look, `photon`. Start nu het bureaublad, vanuit het venster
van de VM (niet vanuit een SSH-sessie):

```sh
classic
```

## Verder

- [Commando's](commands.html): alle commando's en hun opties.
- [Sneltoetsen](keybindings.html): die van de editor, van tmux en van de
  shell.
- [Beperkingen](limitations.html): wat Lepton nog niet doet.
