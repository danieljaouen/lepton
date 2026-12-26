---
title: Vodič
summary: Vođeni obilazak Leptona, od prvog pokretanja do ljuske, uređivača, USB uređaja, zvuka, Bluetootha, nadogradnji, Firefoxa i, na kraju, radne površine.
lang: hr
name: Hrvatski
toc: Na ovoj stranici
---

# Vodič

Ovaj vas obilazak vodi kroz Lepton korak po korak, od preuzimanja do USB
pogona, zvuka, Bluetootha, nadogradnje na novo izdanje, Firefoxa i, kao
posljednji korak, radne površine. Svaka lekcija sadrži naredbe koje
možete isprobati. Upišite ih točno onako kako su napisane, a zatim
slijedite poveznicu na cijeli priručnik.

Retci koji u primjerima počinju znakom `#` komentari su: njih ne
upisujete. U Leptonu `help` ispisuje sve naredbe, a `man COMMAND`
prikazuje stranicu priručnika za naredbu (nalaze se i
[na web-mjestu](man.html)). Postoji i kraći obilazak koji možete proći
unutar samog sustava: `lepton-tutorial` ([njegove lekcije](lepton-tutorial.html)).

## 1. Pokrenite Lepton

Lepton radi u virtualnom računalu na vašem Macu (izrađen je za Apple
silicon i druga 64-bitna ARM računala).

1. Preuzmite ISO s [početne stranice](../#download).
2. U [UTM-u](https://mac.getutm.app/) stvorite novo virtualno računalo:
   **Virtualize → Linux**, odaberite ISO kao sliku za pokretanje i
   dodijelite mu 2 GB memorije ili više (4 GB za Firefox).
3. Pokrenite ga. Nakon nekoliko sekundi pojavljuje se odzivnik, a prijava
   je već obavljena kao `root`.

```sh
neofetch            # što koristite
uname -a
ls /
```

Ovo je **živi** sustav: radi u potpunosti u memoriji, pa sve što
napravite nestaje kad se zaustavi. Sljedećom lekcijom sustav postaje
trajan.

Više: [Prvi koraci](getting-started.html).

## 2. Instalirajte ga na disk

1. Zaustavite virtualno računalo i dodajte disk: **Drives → New →
   VirtIO**, 4 GB ili više.
2. Pokrenite virtualno računalo i izvršite:

   ```sh
   lepton-install
   ```

   Potvrdite disk, a zatim stvorite svoj račun: korisničko ime i
   lozinku. (Ako su na disku drugi sustavi, oni ostaju: Lepton umjesto
   toga nudi praznu particiju ili slobodan prostor.)
3. Izvršite `poweroff`, izbacite ISO (**CD/DVD → Clear**) i ponovno
   pokrenite virtualno računalo.
4. Prijavite se svojim korisničkim imenom i lozinkom.

Disk sada ima dvije particije: `LEPTON-OS`, koja je sam Lepton, i
`LEPTON-DATA`, na kojoj su vaša osobna mapa, vaše aplikacije i vaše
postavke. Novo izdanje zamjenjuje samo prvu (lekcija 17).

Više: [Instalacija na disk](getting-started.html#install-to-a-disk).

## 3. Ljuska

Nalazite se u `lsh`, ljusci Leptona. Radi kao zsh ili bash, s
uređivanjem retka, poviješću, dovršavanjem i starship odzivnikom.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # cjevovodi
sleep 30 &                  # posao u pozadini
jobs
history | tail
```

Pritisnite **Tab** za dovršavanje naredbi i naziva datoteka, **↑** za
povijest, a **C-r** za pretraživanje povijesti (kao u fzf-u: upišite
dijelove naredbe, Enter je vraća). Vaši aliasi dolaze iz vaše datoteke
`~/.zshrc`.

Više: [Ljuska](shell.html).

## 4. Datoteke i uređivač

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # uređivač
```

`le` je uređivač u stilu Spacemacsa: počinjete u normalnom načinu.
Pritisnite `o` za otvaranje novog retka ispod, upišite nešto, pritisnite
**Esc**, a zatim `:wq` za spremanje i izlaz (ili **SPC f s** za
spremanje). Pokreću ga i `vi`, `vim` i `emacs`.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Više: [Uređivač](editor.html).

## 5. Još o uređivaču

`le` radi ono što radi Vim, i još nekoliko stvari koje radi Spacemacs:

- **Makronaredbe**: `qa` snima, `q` zaustavlja, `@a` reproducira
  (`100@a` samo staje na zadnjem retku). Makronaredbe se spremaju:
  sljedeći `le` ih također ima.
- **Visual block**: `C-v` odabire stupce; `I` ili `A` upisuje u svaki
  redak odjednom, a `d`, `y`, `p` izrezuju i lijepe blokove.
- **Registri**: `"ayy` kopira u registar a, `"ap` ga lijepi.
- **Oznake**: `ma` označava mjesto, `'a` vraća se na njega.
- **Zamjena posvuda**: `:%s/old/new/g` u datoteci; `SPC p R` u cijelom
  projektu, uz pitanje kod svakog podudaranja (`y`, `n`, `!` za sve);
  `SPC f S` sprema svaku promijenjenu datoteku.
- **Miš i lijepljenje**: kliknite za pomicanje pokazivača, povucite za
  odabir, kotačić pomiče sadržaj; Ctrl+Shift+V lijepi točno ono što je
  kopirano.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # zatim isprobajte: gg C-v jj I# Esc
```

Više: [Uređivanje u uređivaču le](editing.html).

## 6. tmux

`tmux` dijeli zaslon na prozore i okna, uz vašu datoteku
`~/.tmux.conf`. Prefiks je **C-t**.

```sh
tmux
```

Zatim isprobajte **C-t c** (novi prozor: traži naziv), **C-t n**
(sljedeći prozor), **C-t v** i **C-t s** (dijele okno na dva, jedno
pokraj drugoga ili jedno iznad drugoga) i **C-t d** za odvajanje.
`tmux attach` vraća sesiju.

Više: [tmux](tmux.html).

## 7. Mreža i Wi-Fi

Mreža virtualnog računala radi sama od sebe.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # tekstualni web-preglednik
```

S USB Wi-Fi adapterom proslijeđenim virtualnom računalu (izbornik
**USB** u UTM-u):

```sh
wifi scan
sudo wifi connect MyNetwork     # traži lozinku mreže
wifi
```

Više: [Umrežavanje](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub i SSH

```sh
ssh-keygen                      # vaš ključ, ~/.ssh/id_ed25519
gh auth login                   # token za GitHub
gh ssh-key add                  # prenosi vaš ključ
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` prijavljuje vas na vaša vlastita računala istim ključem.

Više: [git i GitHub](git.html), [SSH](ssh.html).

## 9. Elixir i paketi

Naredbe Leptona napisane su u Elixiru, a možete pisati i vlastite.

```sh
iex                                           # Elixir, interaktivno (C-d ili exit za izlaz)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Više: [Elixir](elixir.html), [Paketi](packages.html).

## 10. Servisi

`svc` održava programe pokrenutima u pozadini i pokreće ih pri
pokretanju sustava.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c za prekid praćenja
sudo svc stop clock
```

Više: [Servisi](services.html).

## 11. Korisnici i sudo

Vaš račun izvršava administrativne naredbe pomoću `sudo`, koji traži
vašu lozinku.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # još jedan račun, koji smije koristiti sudo
sudo passwd sam
```

Više: [Korisnici i sudo](users.html).

## 12. USB uređaji, pogoni i SD kartice

Priključite uređaje u Mac i proslijedite ih virtualnom računalu iz
izbornika **USB** u UTM-u. Čvorišta, tipkovnice i miševi rade čim se
pojave.

```sh
usb                         # USB uređaji, kao stablo čvorišta i priključaka
input                       # tipkovnice, miševi, tableti
```

USB stick ili SD kartica montira se pod `/media` u roku od sekunde-dvije
i dobiva ikonu na radnoj površini (lekcija 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # zatim ga izvucite
```

Više: [USB uređaji](usb.html), [Pogoni i SD kartice](storage.html).

## 13. Više zaslona

Dodijelite virtualnom računalu drugi zaslon (UTM: dodajte **Display**
čija je kartica `virtio-gpu-pci`, a ne `virtio-ramfb`; pogledajte
[zaslone](displays.html)). Radna površina proteže se preko oba zaslona.
Ondje, u prozoru terminala, `photon display` ih ispisuje,
`photon display mirror` prikazuje istu sliku na oba, a
`photon display extend` ponovno ih spaja u jednu radnu površinu.
**Alt+Shift+Right** premješta prozor na sljedeći zaslon. Ako na jednom
zaslonu sve izgleda preveliko, `photon display scale 75 2` smanjuje
prikaz na zaslonu 2, a `photon display scale 100 2` vraća ga na staro.

Više: [Više od jednog zaslona](displays.html).

## 14. Zvuk

Dodijelite virtualnom računalu zvučni uređaj (UTM: **Sound**), a zatim:

```sh
sound test                  # tri tona
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Na radnoj površini rade tipke za glasnoću, a zvučnik na programskoj
traci otvara kontrolu glasnoće.

Više: [Zvuk](sound.html).

## 15. Bluetooth

S USB Bluetooth adapterom proslijeđenim virtualnom računalu stavite
tipkovnicu, miš ili slušalice u način uparivanja, a zatim:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # po nazivu ili adresi
bluetooth
```

Prvi put ovo instalira podršku za Bluetooth (oko 8 MB). Pri uparivanju
tipkovnice prikazuje se broj: upišite ga na Bluetooth tipkovnici i
pritisnite Enter. Nakon uparivanja zvuk se reproducira na slušalicama.

Na radnoj površini runa Bluetootha na programskoj traci radi iste
stvari.

Više: [Bluetooth](bluetooth.html).

## 16. Vaši dotfilesi

Lepton čita prave konfiguracijske datoteke: vaše `~/.zshrc`,
`~/.spacemacs`, `~/.tmux.conf`, starship odzivnik i `~/.gitconfig`.

```sh
keys                        # svi učitani tipkovnički prečaci
keys tmux
```

Više: [Primjena vaših dotfilesa](dotfiles.html).

## 17. Nadogradnja na novo izdanje

Kada izađe novo izdanje:

1. Preuzmite novi ISO i odaberite ga za pogon **CD/DVD** virtualnog
   računala.
2. Pokrenite virtualno računalo, prijavite se i izvršite
   `sudo lepton-install`. Naredba pronalazi vaš Lepton i nadograđuje ga.
3. Izvršite `sudo poweroff`, izbacite ISO i pokrenite virtualno
   računalo.

Zamjenjuje se samo `LEPTON-OS`: vaše datoteke, aplikacije, računi i
postavke ostaju. Nadograditi možete i unutar Leptona, s preuzetim
ISO-om: `sudo lepton-install --iso lepton.iso`, a zatim `sudo reboot`.

Više: [Ažuriranje Leptona](updating.html).

## 18. Firefox

Firefox radi na radnoj površini. Instalirajte ga sada (oko 277 MB) kako
bi bio spreman kad stignete onamo:

```sh
sudo app install firefox
```

Za njega dodijelite virtualnom računalu 4 GB memorije. Reproducira i
videozapise i zvuk.

Više: [Firefox](firefox.html), [ostale aplikacije](apps.html).

## 19. Radna površina

Posljednji korak: grafička radna površina Leptona, s programskom
trakom, ikonama i izbornikom Start. Kad stignete onamo:

- Dvaput kliknite **Terminal** na radnoj površini ili pritisnite
  **Alt+Return**. Svaka naredba iz ovog obilaska radi u njegovim
  prozorima.
- Dvaput kliknite **Firefox** ili u prozoru terminala izvršite
  `firefox https://trylepton.app`.
- Prozore povlačite za naslovnu traku; **Alt+Tab** prebacuje između
  njih.
- U izborniku **Start** (ili **C-Esc**) nalaze se aplikacije. Na
  programskoj traci, pokraj sata, nalaze se glasnoća te Wi-Fi i
  Bluetooth kada za njih postoji hardver.
- **Print** sprema snimku zaslona u `~/Pictures` (**Super+Shift+3** na
  tipkovnici Maca), a isto radi i `screenshot` u prozoru terminala.
- **Exit Desktop** u izborniku Start vraća vas u konzolu (kao i
  **C-Alt-Backspace**); `sudo poweroff` ondje isključuje Lepton.

[Radna površina](desktop.html) sadrži cijeli priručnik i jednostavniji
izgled, `photon`. Sada pokrenite radnu površinu iz prozora virtualnog
računala (ne iz SSH sesije):

```sh
classic
```

## Kamo dalje

- [Naredbe](commands.html): sve naredbe i njihove opcije.
- [Tipkovnički prečaci](keybindings.html): prečaci uređivača, tmuxa i
  ljuske.
- [Ograničenja](limitations.html): što Lepton još ne radi.
