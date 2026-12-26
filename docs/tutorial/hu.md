---
title: Oktatóanyag
summary: Vezetett körút a Leptonban, az első indítástól a shellen, a szerkesztőn, az USB-eszközökön, a hangon, a Bluetooth-on, a frissítéseken és a Firefoxon át egészen az asztalig.
lang: hu
name: Magyar
toc: Ezen az oldalon
---

# Oktatóanyag

Ez a körút lépésről lépésre végigvezet a Leptonon: a letöltéstől az
USB-meghajtókon, a hangon, a Bluetooth-on, az új kiadásra való
frissítésen és a Firefoxon át egészen az utolsó lépésig, az asztalig.
Minden leckében vannak kipróbálható parancsok. Írd be őket pontosan úgy,
ahogy vannak, aztán kövesd a linket a teljes útmutatóhoz.

A példákban a `#` jellel kezdődő sorok megjegyzések: ezeket nem kell
beírnod. A Leptonban a `help` kilistázza az összes parancsot, a
`man COMMAND` pedig megmutatja az adott parancs kézikönyvoldalát
([a webhelyen](man.html) is megtalálod őket). Van egy rövidebb körút is,
amelyet magában az operációs rendszerben járhatsz be:
`lepton-tutorial` ([a leckéi](lepton-tutorial.html)).

## 1. A Lepton futtatása

A Lepton virtuális gépben fut a Maceden (Apple Siliconra és más 64 bites
ARM gépekre készült).

1. Töltsd le az ISO-t a [kezdőlapról](../#download).
2. Az [UTM-ben](https://mac.getutm.app/) hozz létre egy új virtuális
   gépet: **Virtualize → Linux**, válaszd ki az ISO-t rendszerindító
   képfájlnak, és adj neki legalább 2 GB memóriát (a Firefoxhoz 4 GB-ot).
3. Indítsd el. Néhány másodperc múlva egy parancssornál találod magad,
   `root` felhasználóként bejelentkezve.

```sh
neofetch            # mit futtatsz éppen
uname -a
ls /
```

Ez az **élő** rendszer: teljes egészében a memóriában fut, így minden,
amit csinálsz, elvész, amikor leáll. A következő lecke ezt megőrzi.

Bővebben: [Első lépések](getting-started.html).

## 2. Telepítés lemezre

1. Állítsd le a virtuális gépet, és adj hozzá egy legalább 4 GB-os
   lemezt: **Drives → New → VirtIO**.
2. Indítsd el a virtuális gépet, és futtasd:

   ```sh
   lepton-install
   ```

   Erősítsd meg a lemezt, majd hozd létre a fiókodat: egy felhasználónevet
   és egy jelszót. (Ha a lemezen más rendszerek is vannak, azok
   megmaradnak: a Lepton helyettük egy üres partíciót vagy szabad helyet
   ajánl fel.)
3. Futtasd a `poweroff` parancsot, vedd ki az ISO-t (**CD/DVD → Clear**),
   és indítsd újra a virtuális gépet.
4. Jelentkezz be a felhasználóneveddel és a jelszavaddal.

A lemezen most két partíció van: a `LEPTON-OS`, ez maga a Lepton, és a
`LEPTON-DATA`, amely a saját mappádat, az alkalmazásaidat és a
beállításaidat tárolja. Egy új kiadás csak az elsőt cseréli le
(17. lecke).

Bővebben: [Telepítés lemezre](getting-started.html#install-to-a-disk).

## 3. A shell

Most az `lsh` nevű shellben vagy, ez a Lepton parancsértelmezője. Úgy
működik, mint a zsh vagy a bash: van benne sorszerkesztés, előzmények,
kiegészítés és starship prompt.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # csővezetékek
sleep 30 &                  # egy háttérben futó feladat
jobs
history | tail
```

Nyomd meg a **Tab** billentyűt a parancsok és fájlnevek kiegészítéséhez,
a **↑** billentyűt az előzményekhez, a **C-r** kombinációt pedig az
előzmények kereséséhez (fzf-stílusban: írd be egy parancs részeit, és az
Enter visszahozza). Az aliasaid a `~/.zshrc` fájlodból származnak.

Bővebben: [A shell](shell.html).

## 4. Fájlok és a szerkesztő

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # a szerkesztő
```

A `le` egy Spacemacs-stílusú szerkesztő: normál módban indul. Nyomd meg
az `o` billentyűt, hogy új sort nyiss alatta, írj be valamit, nyomd meg
az **Esc** billentyűt, majd a `:wq` paranccsal ments és lépj ki (vagy
ments a **SPC f s** billentyűkkel). A `vi`, a `vim` és az `emacs` is ezt
indítja.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Bővebben: [A szerkesztő](editor.html).

## 5. A szerkesztő további funkciói

A `le` mindent tud, amit a Vim, és néhány dolgot abból is, amit a
Spacemacs:

- **Makrók**: a `qa` rögzít, a `q` leállítja, az `@a` lejátssza (a
  `100@a` magától megáll az utolsó sornál). El is mentődnek: a következő
  `le` is ismeri őket.
- **Visual block**: a `C-v` oszlopokat jelöl ki; az `I` vagy az `A`
  egyszerre minden sorba ír, a `d`, `y`, `p` blokkokat vág ki és illeszt
  be.
- **Regiszterek**: a `"ayy` az „a” regiszterbe másol, a `"ap` beilleszti.
- **Jelölők**: az `ma` megjelöli a helyet, az `'a` visszaugrik oda.
- **Csere mindenhol**: a `:%s/old/new/g` a fájlban; a `SPC p R` az egész
  projektben, minden találatnál rákérdezve (`y`, `n`, vagy `!` az
  összesre); a `SPC f S` minden módosított fájlt elment.
- **Egér és beillesztés**: kattintással mozogsz, húzással jelölsz ki, a
  görgő görget; a Ctrl+Shift+V pontosan azt illeszti be, amit kimásoltál.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # aztán próbáld ki: gg C-v jj I# Esc
```

Bővebben: [Szerkesztés az le-ben](editing.html).

## 6. tmux

A `tmux` ablakokra és panelekre osztja a képernyődet, a
`~/.tmux.conf` fájlod szerint. Az előtag (prefix) a **C-t**.

```sh
tmux
```

Ezután próbáld ki a **C-t c** (új ablak: nevet kér hozzá), a **C-t n**
(a következő ablak), a **C-t v** és a **C-t s** (a panel felosztása
egymás mellé, illetve egymás alá) kombinációt, végül a **C-t d**
kombinációval válj le. A `tmux attach` visszahozza.

Bővebben: [tmux](tmux.html).

## 7. A hálózat és a Wi-Fi

A virtuális gép hálózata magától működik.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # egy szöveges webböngésző
```

Ha egy USB-s Wi-Fi-adaptert átadsz a virtuális gépnek (az UTM **USB**
menüjében):

```sh
wifi scan
sudo wifi connect MyNetwork     # bekéri a jelszót
wifi
```

Bővebben: [Hálózat](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub és SSH

```sh
ssh-keygen                      # a kulcsod, ~/.ssh/id_ed25519
gh auth login                   # egy GitHub-token
gh ssh-key add                  # feltölti a kulcsodat
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

Az `ssh you@server` ugyanazzal a kulccsal jelentkeztet be a saját
gépeidre.

Bővebben: [A git és a GitHub](git.html), [SSH](ssh.html).

## 9. Elixir és csomagok

A Lepton parancsai Elixirben készültek, és te is írhatsz sajátot.

```sh
iex                                           # Elixir, interaktívan (kilépés: C-d vagy exit)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Bővebben: [Elixir](elixir.html), [Csomagok](packages.html).

## 10. Szolgáltatások

Az `svc` a háttérben futtatja a programokat, és rendszerindításkor
elindítja őket.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c: a követés leállítása
sudo svc stop clock
```

Bővebben: [Szolgáltatások](services.html).

## 11. Felhasználók és a sudo

A fiókod a `sudo` segítségével futtat rendszergazdai parancsokat, ez
pedig a jelszavadat kéri.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # még egy fiók, amely használhatja a sudo parancsot
sudo passwd sam
```

Bővebben: [Felhasználók és a sudo](users.html).

## 12. USB-eszközök, meghajtók és SD-kártyák

Csatlakoztasd az eszközöket a Machez, és add át őket a virtuális gépnek
az UTM **USB** menüjéből. A hubok, billentyűzetek és egerek azonnal
működnek, amint megjelennek.

```sh
usb                         # az USB-eszközök, hubok és portok fájaként
input                       # billentyűzetek, egerek, tabletek
```

Egy pendrive vagy SD-kártya egy-két másodpercen belül felcsatolódik a
`/media` alá, és ikont kap az asztalon (19. lecke):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # aztán húzd ki
```

Bővebben: [USB-eszközök](usb.html), [Meghajtók és SD-kártyák](storage.html).

## 13. Több kijelző

Adj a virtuális gépnek egy második kijelzőt (UTM: adj hozzá egy
**Display** eszközt, amelynek kártyája `virtio-gpu-pci`, nem
`virtio-ramfb`; lásd: [kijelzők](displays.html)). Az asztal mindkettőre
kiterjed. Ott egy terminálablakban a `photon display` kilistázza őket, a
`photon display mirror` ugyanazt a képet mutatja mindkettőn, a
`photon display extend` pedig ismét egyetlen asztallá teszi őket. Az
**Alt+Shift+Right** a következő kijelzőre viszi az ablakot. Ha valami
túl nagynak tűnik az egyiken, a `photon display scale 75 2` kisebbre
veszi a 2. kijelzőn, a `photon display scale 100 2` pedig visszaállítja.

Bővebben: [Több kijelző](displays.html).

## 14. Hang

Adj a virtuális gépnek egy hangeszközt (UTM: **Sound**), majd:

```sh
sound test                  # három hangjegy
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Az asztalon működnek a hangerőgombok, a tálcán lévő hangszóró pedig
hangerő-szabályzót nyit meg.

Bővebben: [Hang](sound.html).

## 15. Bluetooth

Ha egy USB-s Bluetooth-adaptert átadsz a virtuális gépnek, tedd
párosítási módba a billentyűzetet, az egeret vagy a fejhallgatót, majd:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # név vagy cím alapján
bluetooth
```

Ez első alkalommal telepíti a Bluetooth-támogatást (kb. 8 MB).
Billentyűzet párosításakor egy szám jelenik meg: írd be a
Bluetooth-billentyűzeten, és nyomd meg az Entert. A párosított
fejhallgatón szól ezután a hang.

Az asztalon a tálca Bluetooth-rúnája ugyanezt teszi.

Bővebben: [Bluetooth](bluetooth.html).

## 16. A dotfile-jaid

A Lepton valódi konfigurációs fájlokat olvas: a `~/.zshrc`, a
`~/.spacemacs`, a `~/.tmux.conf` fájlodat, a starship promptodat és a
`~/.gitconfig` fájlodat.

```sh
keys                        # minden betöltött billentyűparancs
keys tmux
```

Bővebben: [Így érvényesülnek a dotfile-jaid](dotfiles.html).

## 17. Frissítés új kiadásra

Amikor megjelenik egy új kiadás:

1. Töltsd le az új ISO-t, és válaszd ki a virtuális gép **CD/DVD**
   meghajtójához.
2. Indítsd el a virtuális gépet, jelentkezz be, és futtasd a
   `sudo lepton-install` parancsot. Ez megtalálja a Leptonodat, és
   frissíti.
3. Futtasd a `sudo poweroff` parancsot, vedd ki az ISO-t, és indítsd el
   a virtuális gépet.

Csak a `LEPTON-OS` cserélődik le: a fájljaid, alkalmazásaid, fiókjaid és
beállításaid megmaradnak. A Leptonon belülről is frissíthetsz egy
letöltött ISO-val: `sudo lepton-install --iso lepton.iso`, majd
`sudo reboot`.

Bővebben: [A Lepton frissítése](updating.html).

## 18. Firefox

A Firefox az asztalon fut. Telepítsd most (kb. 277 MB), hogy készen
álljon, mire odaérsz:

```sh
sudo app install firefox
```

Ehhez adj a virtuális gépnek 4 GB memóriát. Videót és hangot is
lejátszik.

Bővebben: [Firefox](firefox.html), [további alkalmazások](apps.html).

## 19. Az asztal

Az utolsó lépés: a Lepton grafikus asztala, tálcával, ikonokkal és Start
menüvel. Ha már ott vagy:

- Kattints duplán az asztalon a **Terminal** ikonra, vagy nyomd meg az
  **Alt+Return** kombinációt. A körút minden parancsa működik az
  ablakaiban.
- Kattints duplán a **Firefox** ikonra, vagy futtasd a
  `firefox https://trylepton.app` parancsot egy terminálablakban.
- Az ablakokat a címsoruknál fogva húzhatod; az **Alt+Tab** vált
  közöttük.
- A **Start** menüben (vagy **C-Esc**) vannak az alkalmazások. A tálcán,
  az óra mellett ott a hangerő, valamint a Wi-Fi és a Bluetooth, ha van
  hozzájuk hardver.
- A **Print** képernyőképet ment a `~/Pictures` mappába (Mac
  billentyűzeten **Super+Shift+3**), és ugyanezt teszi a `screenshot`
  parancs is egy terminálablakban.
- A Start menü **Exit Desktop** pontja visszavisz a konzolra (ahogy a
  **C-Alt-Backspace** is); ott a `sudo poweroff` kikapcsolja a Leptont.

A teljes útmutatót [Az asztal](desktop.html) oldalon találod, a
puritánabb kinézettel, a `photon` felülettel együtt. Most indítsd el az
asztalt a virtuális gép ablakából (ne SSH-munkamenetből):

```sh
classic
```

## Merre tovább?

- [Parancsok](commands.html): minden parancs és a kapcsolói.
- [Billentyűparancsok](keybindings.html): a szerkesztőé, a tmuxé és a
  shellé.
- [Korlátok](limitations.html): amit a Lepton még nem tud.
