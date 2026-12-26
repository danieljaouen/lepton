---
title: Tutorial
summary: Un tur ghidat al Lepton-ului, de la prima pornire la shell, editor, dispozitive USB, sunet, Bluetooth, actualizări, Firefox și, la final, desktop.
lang: ro
name: Română
toc: Pe această pagină
---

# Tutorial

Acest tur vă poartă prin Lepton pas cu pas, de la descărcare până la
stick-urile USB, sunet, Bluetooth, trecerea la o versiune nouă, Firefox
și, ca ultim pas, desktopul. Fiecare lecție are comenzi de încercat.
Tastați-le exact așa cum sunt, apoi urmați linkul către ghidul complet.

Liniile care încep cu `#` în exemple sunt comentarii: nu trebuie
tastate. În Lepton, `help` afișează toate comenzile, iar `man COMMAND`
afișează pagina de manual a comenzii (le găsiți și [pe site](man.html)).
Există și un tur mai scurt, pe care îl puteți face chiar în sistemul de
operare: `lepton-tutorial` ([lecțiile lui](lepton-tutorial.html)).

## 1. Rulați Lepton

Lepton rulează într-o mașină virtuală pe Mac-ul dumneavoastră (este
construit pentru Apple silicon și alte mașini ARM pe 64 de biți).

1. Descărcați imaginea ISO de pe [pagina principală](../#download).
2. În [UTM](https://mac.getutm.app/), creați o mașină virtuală nouă:
   **Virtualize → Linux**, alegeți imaginea ISO ca imagine de pornire și
   alocați-i cel puțin 2 GB de memorie (4 GB pentru Firefox).
3. Porniți-o. După câteva secunde apare un prompt, cu sesiunea deschisă
   ca `root`.

```sh
neofetch            # ce sistem rulați
uname -a
ls /
```

Acesta este sistemul **live**: rulează în întregime în memorie, așa că
tot ce faceți se pierde când se oprește. Următoarea lecție îl păstrează.

Mai multe: [Primii pași](getting-started.html).

## 2. Instalați-l pe un disc

1. Opriți mașina virtuală și adăugați un disc: **Drives → New → VirtIO**,
   de cel puțin 4 GB.
2. Porniți mașina virtuală și rulați:

   ```sh
   lepton-install
   ```

   Confirmați discul, apoi creați-vă contul: un nume de utilizator și o
   parolă. (Un disc pe care se află alte sisteme le păstrează: Lepton vă
   oferă în schimb o partiție goală sau spațiu liber.)
3. Rulați `poweroff`, scoateți imaginea ISO (**CD/DVD → Clear**) și
   porniți din nou mașina virtuală.
4. Conectați-vă cu numele de utilizator și parola.

Discul are acum două partiții: `LEPTON-OS`, care este Lepton însuși, și
`LEPTON-DATA`, care conține directorul personal, aplicațiile și setările
dumneavoastră. O versiune nouă o înlocuiește doar pe prima (lecția 17).

Mai multe: [Instalarea pe un disc](getting-started.html#install-to-a-disk).

## 3. Shell-ul

Vă aflați în `lsh`, shell-ul Lepton-ului. Funcționează ca zsh sau bash,
cu editarea liniei, istoric, completare și un prompt starship.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # pipe-uri
sleep 30 &                  # o sarcină în fundal
jobs
history | tail
```

Apăsați **Tab** pentru a completa comenzi și nume de fișiere, **↑**
pentru istoric și **C-r** pentru a căuta în el (ca în fzf: tastați
părți dintr-o comandă, iar Enter o readuce). Aliasurile dumneavoastră
vin din `~/.zshrc`.

Mai multe: [Shell-ul](shell.html).

## 4. Fișierele și editorul

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # editorul
```

`le` este un editor în stilul Spacemacs: porniți în modul normal.
Apăsați `o` pentru a deschide o linie dedesubt, tastați ceva, apăsați
**Esc**, apoi `:wq` pentru a salva și a ieși (sau **SPC f s** pentru a
salva). `vi`, `vim` și `emacs` îl pornesc și ele.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Mai multe: [Editorul](editor.html).

## 5. Mai multe despre editor

`le` face tot ce face Vim și câteva dintre lucrurile pe care le face
Spacemacs:

- **Macrocomenzi**: `qa` înregistrează, `q` oprește, `@a` redă (`100@a`
  se oprește singur la ultima linie). Sunt salvate: următorul `le` le are
  și el.
- **Visual block**: `C-v` selectează coloane; `I` sau `A` scrie pe toate
  liniile deodată, iar `d`, `y`, `p` taie și lipesc blocuri.
- **Registre**: `"ayy` copiază în registrul a, `"ap` îl lipește.
- **Marcaje**: `ma` marchează locul, `'a` vă duce înapoi la el.
- **Înlocuire peste tot**: `:%s/old/new/g` în fișier; `SPC p R` în tot
  proiectul, cu întrebare la fiecare potrivire (`y`, `n`, `!` pentru
  toate); `SPC f S` salvează toate fișierele modificate.
- **Mouse și lipire**: un clic mută cursorul, tragerea selectează,
  rotița derulează; Ctrl+Shift+V lipește exact ce ați copiat.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # apoi încercați: gg C-v jj I# Esc
```

Mai multe: [Editarea în le](editing.html).

## 6. tmux

`tmux` vă împarte ecranul în ferestre și panouri, folosind fișierul
dumneavoastră `~/.tmux.conf`. Prefixul este **C-t**.

```sh
tmux
```

Apoi încercați **C-t c** (o fereastră nouă: vă cere un nume), **C-t n**
(următoarea), **C-t v** și **C-t s** (împart panoul în două, unul lângă
altul sau unul deasupra celuilalt) și **C-t d** pentru a vă detașa.
`tmux attach` readuce sesiunea.

Mai multe: [tmux](tmux.html).

## 7. Rețeaua și Wi-Fi

Rețeaua mașinii virtuale funcționează de la sine.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # un browser web în mod text
```

Cu un adaptor Wi-Fi USB transmis mașinii virtuale (meniul **USB** din
UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # cere parola rețelei
wifi
```

Mai multe: [Rețeaua](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub și SSH

```sh
ssh-keygen                      # cheia dumneavoastră, ~/.ssh/id_ed25519
gh auth login                   # un token GitHub
gh ssh-key add                  # încărcați cheia
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` vă conectează la propriile mașini cu aceeași cheie.

Mai multe: [git și GitHub](git.html), [SSH](ssh.html).

## 9. Elixir și pachetele

Comenzile Lepton-ului sunt scrise în Elixir și le puteți scrie și pe
ale dumneavoastră.

```sh
iex                                           # Elixir, interactiv (C-d sau exit pentru a ieși)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Mai multe: [Elixir](elixir.html), [Pachete](packages.html).

## 10. Serviciile

`svc` menține programele în funcțiune în fundal și le pornește la
pornirea sistemului.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c pentru a opri urmărirea
sudo svc stop clock
```

Mai multe: [Servicii](services.html).

## 11. Utilizatorii și sudo

Contul dumneavoastră rulează comenzi administrative cu `sudo`, care vă
cere parola.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # un alt cont, care poate folosi sudo
sudo passwd sam
```

Mai multe: [Utilizatori și sudo](users.html).

## 12. Dispozitive USB, unități și carduri SD

Conectați dispozitivele la Mac și transmiteți-le mașinii virtuale din
meniul **USB** al UTM. Hub-urile, tastaturile și mouse-urile funcționează
imediat ce apar.

```sh
usb                         # dispozitivele USB, ca arbore de hub-uri și porturi
input                       # tastaturi, mouse-uri, tablete
```

Un stick USB sau un card SD este montat în `/media` în una-două secunde
și primește o pictogramă pe desktop (lecția 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # apoi deconectați-l
```

Mai multe: [Dispozitive USB](usb.html), [Unități și carduri SD](storage.html).

## 13. Mai multe ecrane

Adăugați mașinii virtuale un al doilea ecran (în UTM: adăugați un
**Display** a cărui placă este `virtio-gpu-pci`, nu `virtio-ramfb`;
vedeți [ecranele](displays.html)). Desktopul se întinde pe amândouă.
Acolo, într-o fereastră de terminal, `photon display` le afișează,
`photon display mirror` arată aceeași imagine pe amândouă, iar
`photon display extend` le face din nou un singur desktop.
**Alt+Shift+Right** mută o fereastră pe ecranul următor. Dacă pe unul
dintre ele totul pare prea mare, `photon display scale 75 2` micșorează
elementele pe ecranul 2, iar `photon display scale 100 2` le readuce la
dimensiunea inițială.

Mai multe: [Mai multe ecrane](displays.html).

## 14. Sunetul

Adăugați mașinii virtuale un dispozitiv de sunet (în UTM: **Sound**),
apoi:

```sh
sound test                  # trei note
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Pe desktop, tastele de volum funcționează, iar difuzorul din bara de
activități deschide un control al volumului.

Mai multe: [Sunet](sound.html).

## 15. Bluetooth

Cu un adaptor Bluetooth USB transmis mașinii virtuale, puneți o
tastatură, un mouse sau o pereche de căști în modul de asociere, apoi:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # după nume sau adresă
bluetooth
```

Prima dată, comanda instalează suportul pentru Bluetooth (aproximativ
8 MB). La asocierea unei tastaturi apare un număr: tastați-l pe
tastatura Bluetooth și apăsați Enter. Căștile asociate devin
dispozitivul pe care se redă sunetul.

Pe desktop, simbolul Bluetooth din bara de activități face aceleași
lucruri.

Mai multe: [Bluetooth](bluetooth.html).

## 16. Dotfile-urile dumneavoastră

Lepton citește fișiere de configurare reale: `~/.zshrc`, `~/.spacemacs`,
`~/.tmux.conf`, promptul starship și `~/.gitconfig`.

```sh
keys                        # toate comenzile rapide de la tastatură încărcate
keys tmux
```

Mai multe: [Dotfile-urile dumneavoastră, aplicate](dotfiles.html).

## 17. Treceți la o versiune nouă

Când apare o versiune nouă:

1. Descărcați noua imagine ISO și alegeți-o pentru unitatea **CD/DVD** a
   mașinii virtuale.
2. Porniți mașina virtuală, conectați-vă și rulați `sudo lepton-install`.
   Acesta găsește sistemul Lepton existent și îl actualizează.
3. Rulați `sudo poweroff`, scoateți imaginea ISO și porniți mașina
   virtuală.

Doar partiția `LEPTON-OS` este înlocuită: fișierele, aplicațiile,
conturile și setările rămân. Puteți actualiza și din Lepton, cu o
imagine ISO descărcată: `sudo lepton-install --iso lepton.iso`, apoi
`sudo reboot`.

Mai multe: [Actualizarea Lepton-ului](updating.html).

## 18. Firefox

Firefox rulează pe desktop. Instalați-l acum (aproximativ 277 MB), ca să
fie gata când ajungeți acolo:

```sh
sudo app install firefox
```

Alocați mașinii virtuale 4 GB de memorie pentru el. Poate reda și video,
și sunet.

Mai multe: [Firefox](firefox.html), [alte aplicații](apps.html).

## 19. Desktopul

Ultimul pas: desktopul grafic al Lepton-ului, cu o bară de activități,
pictograme și un meniu Start. După ce ajungeți acolo:

- Faceți dublu clic pe **Terminal** pe desktop sau apăsați
  **Alt+Return**. Toate comenzile din acest tur funcționează în
  ferestrele lui.
- Faceți dublu clic pe **Firefox** sau rulați
  `firefox https://trylepton.app` într-o fereastră de terminal.
- Trageți ferestrele de bara de titlu; **Alt+Tab** comută între ele.
- **Start** (sau **C-Esc**) conține aplicațiile. Bara de activități are,
  lângă ceas, volumul și, dacă există hardware pentru ele, Wi-Fi și
  Bluetooth.
- **Print** salvează o captură de ecran în `~/Pictures`
  (**Super+Shift+3** pe o tastatură de Mac), la fel ca `screenshot` într-o
  fereastră de terminal.
- **Exit Desktop** din meniul Start vă duce înapoi la consolă (la fel și
  **C-Alt-Backspace**); acolo, `sudo poweroff` oprește Lepton-ul.

[Desktopul](desktop.html) conține ghidul complet și aspectul mai simplu,
`photon`. Acum porniți desktopul din fereastra mașinii virtuale (nu
dintr-o sesiune SSH):

```sh
classic
```

## Ce urmează

- [Comenzi](commands.html): toate comenzile și opțiunile lor.
- [Comenzi rapide de la tastatură](keybindings.html): ale editorului,
  ale tmux și ale shell-ului.
- [Limitări](limitations.html): ce nu face încă Lepton.
