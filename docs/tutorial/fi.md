---
title: Opetusohjelma
summary: Opastettu kierros Leptonissa ensimmäisestä käynnistyksestä komentotulkkiin, editoriin, USB-laitteisiin, ääneen, Bluetoothiin, päivityksiin, Firefoxiin ja lopuksi työpöytään.
lang: fi
name: Suomi
toc: Tällä sivulla
---

# Opetusohjelma

Tämä kierros vie sinut Leptonin läpi askel kerrallaan: lataamisesta
USB-asemiin, ääneen, Bluetoothiin, uuteen versioon päivittämiseen,
Firefoxiin ja viimeisenä vaiheena työpöytään. Jokaisessa oppitunnissa on
komentoja kokeiltavaksi. Kirjoita ne sellaisinaan ja seuraa sitten
linkkiä koko oppaaseen.

Esimerkkien rivit, jotka alkavat merkillä `#`, ovat kommentteja: niitä
ei kirjoiteta. Leptonissa `help` listaa kaikki komennot ja `man COMMAND`
näyttää komennon ohjesivun (ne ovat myös [sivustolla](man.html)). Itse
käyttöjärjestelmässä voit käydä läpi myös lyhyemmän kierroksen:
`lepton-tutorial` ([sen oppitunnit](lepton-tutorial.html)).

## 1. Käynnistä Lepton

Lepton toimii virtuaalikoneessa Macillasi (se on tehty Apple silicon
-koneille ja muille 64-bittisille ARM-koneille).

1. Lataa ISO [etusivulta](../#download).
2. Luo [UTM:ssä](https://mac.getutm.app/) uusi virtuaalikone:
   **Virtualize → Linux**, valitse ISO käynnistyslevykuvaksi ja anna
   sille vähintään 2 GB muistia (Firefoxia varten 4 GB).
3. Käynnistä se. Muutaman sekunnin kuluttua näet kehotteen, ja olet
   kirjautuneena käyttäjänä `root`.

```sh
neofetch            # mitä järjestelmää käytät
uname -a
ls /
```

Tämä on **live-järjestelmä**: se toimii kokonaan muistissa, joten kaikki
tekemäsi katoaa, kun se pysähtyy. Seuraavassa oppitunnissa teet siitä
pysyvän.

Lisää: [Aloittaminen](getting-started.html).

## 2. Asenna se levylle

1. Pysäytä virtuaalikone ja lisää levy: **Drives → New → VirtIO**,
   vähintään 4 GB.
2. Käynnistä virtuaalikone ja suorita:

   ```sh
   lepton-install
   ```

   Vahvista levy ja luo sitten tilisi: käyttäjänimi ja salasana. (Jos
   levyllä on muita järjestelmiä, ne säilyvät: Lepton tarjoaa sen
   sijaan tyhjää osiota tai vapaata tilaa.)
3. Suorita `poweroff`, poista ISO (**CD/DVD → Clear**) ja käynnistä
   virtuaalikone uudelleen.
4. Kirjaudu sisään käyttäjänimelläsi ja salasanallasi.

Levyllä on nyt kaksi osiota: `LEPTON-OS`, joka on itse Lepton, ja
`LEPTON-DATA`, jossa ovat kotihakemistosi, sovelluksesi ja asetuksesi.
Uusi versio korvaa vain ensimmäisen (oppitunti 17).

Lisää: [Asennus levylle](getting-started.html#install-to-a-disk).

## 3. Komentotulkki

Olet Leptonin komentotulkissa `lsh`. Se toimii kuten zsh tai bash:
siinä on rivinmuokkaus, historia, täydennys ja starship-kehote.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # putket
sleep 30 &                  # taustatyö
jobs
history | tail
```

Paina **Tab** täydentääksesi komentoja ja tiedostonimiä, **↑**
selataksesi historiaa ja **C-r** hakeaksesi siitä (kuten fzf:ssä:
kirjoita komennon osia, ja Enter tuo komennon takaisin). Aliaksesi
tulevat tiedostostasi `~/.zshrc`.

Lisää: [Komentotulkki](shell.html).

## 4. Tiedostot ja editori

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # editori
```

`le` on Spacemacs-tyylinen editori: aloitat normaalitilassa. Paina `o`
avataksesi uuden rivin alapuolelle, kirjoita jotain, paina **Esc** ja
sitten `:wq` tallentaaksesi ja lopettaaksesi (tai **SPC f s**
pelkkään tallentamiseen). Myös `vi`, `vim` ja `emacs` käynnistävät sen.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Lisää: [Editori](editor.html).

## 5. Lisää editorista

`le` tekee sen, mitä Vim tekee, ja muutaman asian, joita Spacemacs
tekee:

- **Makrot**: `qa` aloittaa nauhoituksen, `q` lopettaa sen, `@a` toistaa
  (`100@a` pysähtyy itsestään viimeiselle riville). Ne tallentuvat: ne
  ovat käytössä myös seuraavassa `le`-istunnossa.
- **Visual block**: `C-v` valitsee sarakkeita; `I` tai `A` kirjoittaa
  kaikille riveille kerralla, ja `d`, `y`, `p` leikkaavat ja liittävät
  lohkoja.
- **Rekisterit**: `"ayy` kopioi rekisteriin a, `"ap` liittää sen.
- **Merkit**: `ma` merkitsee kohdan, `'a` palaa siihen.
- **Korvaa kaikkialla**: `:%s/old/new/g` tiedostossa; `SPC p R` koko
  projektissa, ja se kysyy jokaisen osuman kohdalla (`y`, `n`, `!`
  kaikille); `SPC f S` tallentaa kaikki muuttuneet tiedostot.
- **Hiiri ja liittäminen**: napsauta siirtyäksesi, vedä valitaksesi,
  rulla vierittää; Ctrl+Shift+V liittää täsmälleen sen, minkä kopioit.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # kokeile sitten: gg C-v jj I# Esc
```

Lisää: [Muokkaaminen le-editorilla](editing.html).

## 6. tmux

`tmux` jakaa näyttösi ikkunoihin ja ruutuihin, ja se käyttää
tiedostoasi `~/.tmux.conf`. Etuliite on **C-t**.

```sh
tmux
```

Kokeile sitten **C-t c** (uusi ikkuna: se kysyy nimeä), **C-t n**
(seuraava ikkuna), **C-t v** ja **C-t s** (jaa ruutu rinnakkain tai
päällekkäin) ja **C-t d** irrottautuaksesi. `tmux attach` tuo sen
takaisin.

Lisää: [tmux](tmux.html).

## 7. Verkko ja Wi-Fi

Virtuaalikoneen verkko toimii itsestään.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # tekstipohjainen verkkoselain
```

Kun virtuaalikoneelle on välitetty USB-liitäntäinen Wi-Fi-sovitin
(UTM:n valikko **USB**):

```sh
wifi scan
sudo wifi connect MyNetwork     # kysyy salalausetta
wifi
```

Lisää: [Verkkoyhteydet](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub ja SSH

```sh
ssh-keygen                      # avaimesi, ~/.ssh/id_ed25519
gh auth login                   # GitHubin käyttöoikeustunnus
gh ssh-key add                  # lähetä avaimesi
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` kirjautuu omille koneillesi samalla avaimella.

Lisää: [git ja GitHub](git.html), [SSH](ssh.html).

## 9. Elixir ja paketit

Leptonin komennot on kirjoitettu Elixirillä, ja voit kirjoittaa omiasi.

```sh
iex                                           # Elixir vuorovaikutteisesti (poistu: C-d tai exit)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Lisää: [Elixir](elixir.html), [Paketit](packages.html).

## 10. Palvelut

`svc` pitää ohjelmat käynnissä taustalla ja käynnistää ne, kun kone
käynnistyy.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c lopettaa seuraamisen
sudo svc stop clock
```

Lisää: [Palvelut](services.html).

## 11. Käyttäjät ja sudo

Tililläsi voit suorittaa ylläpitokomentoja komennolla `sudo`, joka
kysyy salasanaasi.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # toinen tili, joka saa käyttää komentoa sudo
sudo passwd sam
```

Lisää: [Käyttäjät ja sudo](users.html).

## 12. USB-laitteet, asemat ja SD-kortit

Liitä laitteet Maciin ja välitä ne virtuaalikoneelle UTM:n valikosta
**USB**. Keskittimet, näppäimistöt ja hiiret toimivat heti, kun ne
ilmestyvät.

```sh
usb                         # USB-laitteet keskittimien ja porttien puuna
input                       # näppäimistöt, hiiret, piirtopöydät
```

USB-muistitikku tai SD-kortti liitetään hakemistoon `/media` sekunnissa
tai kahdessa, ja se saa kuvakkeen työpöydälle (oppitunti 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # irrota se sitten
```

Lisää: [USB-laitteet](usb.html), [Asemat ja SD-kortit](storage.html).

## 13. Lisää näyttöjä

Anna virtuaalikoneelle toinen näyttö (UTM: lisää **Display**, jonka
kortti on `virtio-gpu-pci`, ei `virtio-ramfb`; katso
[näytöt](displays.html)). Työpöytä levittäytyy molempiin. Siellä
pääteikkunassa `photon display` listaa näytöt, `photon display mirror`
näyttää saman kuvan molemmissa ja `photon display extend` tekee niistä
taas yhden työpöydän. **Alt+Shift+Right** siirtää ikkunan seuraavaan
näyttöön. Jos kaikki näyttää jossakin näytössä liian suurelta,
`photon display scale 75 2` pienentää näytön 2 sisältöä, ja
`photon display scale 100 2` palauttaa sen ennalleen.

Lisää: [Useampi kuin yksi näyttö](displays.html).

## 14. Ääni

Anna virtuaalikoneelle äänilaite (UTM: **Sound**) ja kokeile sitten:

```sh
sound test                  # kolme säveltä
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Työpöydällä äänenvoimakkuusnäppäimet toimivat, ja tehtäväpalkin
kaiutinkuvake avaa äänenvoimakkuuden säätimen.

Lisää: [Ääni](sound.html).

## 15. Bluetooth

Kun virtuaalikoneelle on välitetty USB-liitäntäinen Bluetooth-sovitin,
aseta näppäimistö, hiiri tai kuulokkeet paritustilaan ja suorita sitten:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # nimellä tai osoitteella
bluetooth
```

Ensimmäisellä kerralla tämä asentaa Bluetooth-tuen (noin 8 MB).
Näppäimistöä paritettaessa näytölle tulee numero: kirjoita se
Bluetooth-näppäimistöllä ja paina Enter. Paritetuista kuulokkeista tulee
laite, josta ääni kuuluu.

Työpöydällä tehtäväpalkin Bluetooth-riimu tekee samat asiat.

Lisää: [Bluetooth](bluetooth.html).

## 16. Omat asetustiedostosi

Lepton lukee oikeita asetustiedostoja: tiedostosi `~/.zshrc`,
`~/.spacemacs` ja `~/.tmux.conf`, starship-kehotteesi ja tiedoston
`~/.gitconfig`.

```sh
keys                        # kaikki ladatut pikanäppäimet
keys tmux
```

Lisää: [Asetustiedostosi käytössä](dotfiles.html).

## 17. Päivitä uuteen versioon

Kun uusi versio julkaistaan:

1. Lataa uusi ISO ja valitse se virtuaalikoneen **CD/DVD**-asemaan.
2. Käynnistä virtuaalikone, kirjaudu sisään ja suorita
   `sudo lepton-install`. Se löytää Leptonisi ja päivittää sen.
3. Suorita `sudo poweroff`, poista ISO ja käynnistä virtuaalikone.

Vain `LEPTON-OS` korvataan: tiedostosi, sovelluksesi, tilisi ja
asetuksesi säilyvät. Voit myös päivittää Leptonin sen sisältä ladatulla
ISO-tiedostolla: `sudo lepton-install --iso lepton.iso` ja sitten
`sudo reboot`.

Lisää: [Leptonin päivittäminen](updating.html).

## 18. Firefox

Firefox toimii työpöydällä. Asenna se nyt (noin 277 MB), niin se on
valmiina, kun pääset sinne:

```sh
sudo app install firefox
```

Anna virtuaalikoneelle sitä varten 4 GB muistia. Se toistaa myös videota
ja ääntä.

Lisää: [Firefox](firefox.html), [muut sovellukset](apps.html).

## 19. Työpöytä

Viimeinen vaihe: Leptonin graafinen työpöytä, jossa on tehtäväpalkki,
kuvakkeet ja Start-valikko. Kun olet siellä:

- Kaksoisnapsauta työpöydän kuvaketta **Terminal** tai paina
  **Alt+Return**. Kaikki tämän kierroksen komennot toimivat sen
  ikkunoissa.
- Kaksoisnapsauta kuvaketta **Firefox** tai suorita pääteikkunassa
  `firefox https://trylepton.app`.
- Vedä ikkunoita niiden otsikkopalkista; **Alt+Tab** vaihtaa niiden
  välillä.
- **Start** (tai **C-Esc**) sisältää sovellukset. Tehtäväpalkissa kellon
  vieressä on äänenvoimakkuus sekä Wi-Fi ja Bluetooth, kun niille on
  laitteisto.
- **Print** tallentaa kuvakaappauksen kansioon `~/Pictures` (Macin
  näppäimistöllä **Super+Shift+3**), ja samoin tekee `screenshot`
  pääteikkunassa.
- Start-valikon **Exit Desktop** palaa konsoliin (samoin
  **C-Alt-Backspace**); siellä `sudo poweroff` sammuttaa Leptonin.

[Työpöytä](desktop.html) sisältää koko oppaan sekä yksinkertaisemman
ulkoasun, `photon`. Käynnistä nyt työpöytä virtuaalikoneen ikkunasta
(ei SSH-istunnosta):

```sh
classic
```

## Mihin seuraavaksi

- [Komennot](commands.html): kaikki komennot ja niiden valitsimet.
- [Pikanäppäimet](keybindings.html): editorin, tmuxin ja komentotulkin.
- [Rajoitukset](limitations.html): mitä Lepton ei vielä tee.
