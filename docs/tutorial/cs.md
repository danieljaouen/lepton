---
title: Tutoriál
summary: Prohlídka Leptonu krok za krokem, od prvního spuštění přes shell, editor, zařízení USB, zvuk, Bluetooth, aktualizace a Firefox až po pracovní plochu.
lang: cs
name: Čeština
toc: Na této stránce
---

# Tutoriál

Tato prohlídka vás provede Leptonem krok za krokem: od stažení přes USB
disky, zvuk, Bluetooth a přechod na nové vydání až po Firefox a jako
poslední krok pracovní plochu. Každá lekce obsahuje příkazy k vyzkoušení.
Napište je přesně tak, jak jsou, a pak pokračujte odkazem na úplnou
příručku.

Řádky začínající znakem `#` jsou v příkladech komentáře: ty nepište.
V Leptonu vypíše `help` všechny příkazy a `man COMMAND` zobrazí
manuálovou stránku příkazu (najdete je i [na webu](man.html)). Kratší
prohlídku můžete absolvovat přímo v systému: `lepton-tutorial`
([její lekce](lepton-tutorial.html)).

## 1. Spusťte Lepton

Lepton běží ve virtuálním počítači na vašem Macu (je určen pro Apple
silicon a další 64bitové počítače ARM).

1. Stáhněte ISO z [domovské stránky](../#download).
2. V [UTM](https://mac.getutm.app/) vytvořte nový virtuální počítač:
   **Virtualize → Linux**, jako zaváděcí obraz zvolte ISO a přidělte mu
   alespoň 2 GB paměti (pro Firefox 4 GB).
3. Spusťte ho. Po několika sekundách se objeví výzva příkazového řádku
   s přihlášeným uživatelem `root`.

```sh
neofetch            # co právě používáte
uname -a
ls /
```

Toto je **živý** systém: běží celý v paměti, takže vše, co uděláte, po
jeho zastavení zmizí. Příští lekce ho zachová.

Více: [Začínáme](getting-started.html).

## 2. Nainstalujte ho na disk

1. Zastavte virtuální počítač a přidejte disk: **Drives → New → VirtIO**,
   4 GB nebo více.
2. Spusťte virtuální počítač a zadejte:

   ```sh
   lepton-install
   ```

   Potvrďte disk a pak si vytvořte účet: uživatelské jméno a heslo.
   (Disk, na kterém jsou jiné systémy, o ně nepřijde: Lepton místo toho
   nabídne prázdný oddíl nebo volné místo.)
3. Zadejte `poweroff`, vysuňte ISO (**CD/DVD → Clear**) a virtuální
   počítač znovu spusťte.
4. Přihlaste se svým uživatelským jménem a heslem.

Disk má nyní dva oddíly: `LEPTON-OS`, což je samotný Lepton, a
`LEPTON-DATA` s vaší domovskou složkou, aplikacemi a nastavením. Nové
vydání nahradí jen první z nich (lekce 17).

Více: [Instalace na disk](getting-started.html#install-to-a-disk).

## 3. Shell

Nacházíte se v `lsh`, shellu Leptonu. Funguje jako zsh nebo bash:
s úpravami řádku, historií, doplňováním a promptem starship.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # roury
sleep 30 &                  # úloha na pozadí
jobs
history | tail
```

Klávesou **Tab** doplníte příkazy a názvy souborů, **↑** prochází
historii a **C-r** v ní hledá (jako fzf: napište části příkazu a Enter
ho vrátí zpět). Vaše aliasy pocházejí z `~/.zshrc`.

Více: [Shell](shell.html).

## 4. Soubory a editor

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # editor
```

`le` je editor ve stylu Spacemacsu: začínáte v normálním režimu.
Stiskněte `o` pro otevření nového řádku pod kurzorem, něco napište,
stiskněte **Esc** a pak `:wq` pro uložení a ukončení (nebo **SPC f s**
pro uložení). Spouštějí ho také `vi`, `vim` a `emacs`.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Více: [Editor](editor.html).

## 5. Další možnosti editoru

`le` umí to, co Vim, a k tomu několik věcí ze Spacemacsu:

- **Makra**: `qa` nahrává, `q` nahrávání zastaví, `@a` makro přehraje
  (`100@a` se na posledním řádku zastaví samo). Makra se ukládají: příští
  `le` je bude mít také.
- **Visual block**: `C-v` vybírá sloupce; `I` nebo `A` píše na všechny
  řádky najednou, `d`, `y`, `p` vyjímají a vkládají bloky.
- **Registry**: `"ayy` zkopíruje řádek do registru a, `"ap` ho vloží.
- **Značky**: `ma` označí místo, `'a` se na něj vrátí.
- **Nahrazení všude**: `:%s/old/new/g` v souboru; `SPC p R` v celém
  projektu, s dotazem u každé shody (`y`, `n`, `!` pro všechny);
  `SPC f S` uloží všechny změněné soubory.
- **Myš a vkládání**: kliknutím přesunete kurzor, tažením vyberete text,
  kolečko posouvá; Ctrl+Shift+V vloží přesně to, co je ve schránce.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # pak zkuste: gg C-v jj I# Esc
```

Více: [Úpravy v le](editing.html).

## 6. tmux

`tmux` rozdělí obrazovku na okna a panely podle vašeho
`~/.tmux.conf`. Prefix je **C-t**.

```sh
tmux
```

Pak zkuste **C-t c** (nové okno: zeptá se na název), **C-t n** (další
okno), **C-t v** a **C-t s** (rozdělí panel vedle sebe, nebo nad sebe)
a **C-t d** pro odpojení. `tmux attach` relaci vrátí zpět.

Více: [tmux](tmux.html).

## 7. Síť a Wi-Fi

Síť virtuálního počítače funguje sama od sebe.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # textový webový prohlížeč
```

S USB adaptérem Wi-Fi předaným virtuálnímu počítači (nabídka **USB**
v UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # zeptá se na heslo
wifi
```

Více: [Síť](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub a SSH

```sh
ssh-keygen                      # váš klíč, ~/.ssh/id_ed25519
gh auth login                   # token pro GitHub
gh ssh-key add                  # nahraje váš klíč
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` vás stejným klíčem přihlásí k vašim vlastním počítačům.

Více: [git a GitHub](git.html), [SSH](ssh.html).

## 9. Elixir a balíčky

Příkazy Leptonu jsou napsané v Elixiru a můžete psát i vlastní.

```sh
iex                                           # interaktivní Elixir (ukončíte C-d nebo exit)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Více: [Elixir](elixir.html), [Balíčky](packages.html).

## 10. Služby

`svc` udržuje programy spuštěné na pozadí a spouští je při startu
systému.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c ukončí sledování
sudo svc stop clock
```

Více: [Služby](services.html).

## 11. Uživatelé a sudo

Váš účet spouští administrátorské příkazy pomocí `sudo`, které se zeptá
na vaše heslo.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # další účet, který smí používat sudo
sudo passwd sam
```

Více: [Uživatelé a sudo](users.html).

## 12. Zařízení USB, disky a karty SD

Připojte zařízení k Macu a předejte je virtuálnímu počítači z nabídky
**USB** v UTM. Rozbočovače, klávesnice a myši fungují, jakmile se
objeví.

```sh
usb                         # zařízení USB jako strom rozbočovačů a portů
input                       # klávesnice, myši, tablety
```

USB flash disk nebo karta SD se do jedné až dvou sekund připojí pod
`/media` a dostane ikonu na pracovní ploše (lekce 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # pak ho vytáhněte
```

Více: [Zařízení USB](usb.html), [Disky a karty SD](storage.html).

## 13. Více displejů

Přidejte virtuálnímu počítači druhý displej (v UTM přidejte **Display**,
jehož karta je `virtio-gpu-pci`, ne `virtio-ramfb`; viz
[displeje](displays.html)). Pracovní plocha se roztáhne přes oba. Tam
v okně terminálu `photon display` displeje vypíše,
`photon display mirror` zobrazí na obou stejný obraz a
`photon display extend` z nich opět udělá jednu plochu.
**Alt+Shift+Right** přesune okno na další displej. Pokud na jednom
z nich vypadá vše příliš velké, `photon display scale 75 2` vše na
displeji 2 zmenší a `photon display scale 100 2` vrátí původní
velikost.

Více: [Více než jeden displej](displays.html).

## 14. Zvuk

Přidejte virtuálnímu počítači zvukové zařízení (v UTM: **Sound**) a pak:

```sh
sound test                  # tři tóny
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Na pracovní ploše fungují klávesy hlasitosti a reproduktor na hlavním
panelu otevře ovládání hlasitosti.

Více: [Zvuk](sound.html).

## 15. Bluetooth

S USB adaptérem Bluetooth předaným virtuálnímu počítači přepněte
klávesnici, myš nebo sluchátka do režimu párování a pak:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # podle názvu nebo adresy
bluetooth
```

Při prvním použití se nainstaluje podpora Bluetooth (asi 8 MB). Při
párování klávesnice se zobrazí číslo: napište ho na bluetoothové
klávesnici a stiskněte Enter. Zvuk se pak bude přehrávat ve spárovaných
sluchátkách.

Na pracovní ploše dělá totéž runa Bluetooth na hlavním panelu.

Více: [Bluetooth](bluetooth.html).

## 16. Vaše dotfiles

Lepton čte skutečné konfigurační soubory: váš `~/.zshrc`, `~/.spacemacs`,
`~/.tmux.conf`, prompt starship a `~/.gitconfig`.

```sh
keys                        # všechny načtené klávesové zkratky
keys tmux
```

Více: [Vaše dotfiles v praxi](dotfiles.html).

## 17. Přechod na nové vydání

Když vyjde nové vydání:

1. Stáhněte nové ISO a zvolte ho pro mechaniku **CD/DVD** virtuálního
   počítače.
2. Spusťte virtuální počítač, přihlaste se a zadejte
   `sudo lepton-install`. Najde váš Lepton a aktualizuje ho.
3. Zadejte `sudo poweroff`, vysuňte ISO a spusťte virtuální počítač.

Nahradí se jen `LEPTON-OS`: vaše soubory, aplikace, účty a nastavení
zůstanou. Aktualizovat můžete i přímo z Leptonu pomocí staženého ISO:
`sudo lepton-install --iso lepton.iso` a pak `sudo reboot`.

Více: [Aktualizace Leptonu](updating.html).

## 18. Firefox

Firefox běží na pracovní ploše. Nainstalujte ho hned teď (asi 277 MB),
ať je připravený, až se tam dostanete:

```sh
sudo app install firefox
```

Přidělte kvůli němu virtuálnímu počítači 4 GB paměti. Přehrává i video
a zvuk.

Více: [Firefox](firefox.html), [další aplikace](apps.html).

## 19. Pracovní plocha

Poslední krok: grafická pracovní plocha Leptonu s hlavním panelem,
ikonami a nabídkou Start. Až tam budete:

- Poklepejte na **Terminal** na pracovní ploše nebo stiskněte
  **Alt+Return**. V jeho oknech fungují všechny příkazy z této prohlídky.
- Poklepejte na **Firefox** nebo v okně terminálu spusťte
  `firefox https://trylepton.app`.
- Okna přetahujte za záhlaví; **Alt+Tab** mezi nimi přepíná.
- **Start** (nebo **C-Esc**) obsahuje aplikace. Na hlavním panelu je
  vedle hodin hlasitost a také Wi-Fi a Bluetooth, pokud je pro ně
  k dispozici hardware.
- **Print** uloží snímek obrazovky do `~/Pictures` (na klávesnici Macu
  **Super+Shift+3**), stejně jako `screenshot` v okně terminálu.
- **Exit Desktop** v nabídce Start vás vrátí do konzole (stejně jako
  **C-Alt-Backspace**); `sudo poweroff` tam Lepton vypne.

[Pracovní plocha](desktop.html) obsahuje úplnou příručku i jednodušší
vzhled, `photon`. Nyní spusťte pracovní plochu, a to z okna virtuálního
počítače (ne z relace SSH):

```sh
classic
```

## Kam dál

- [Příkazy](commands.html): všechny příkazy a jejich volby.
- [Klávesové zkratky](keybindings.html): editoru, tmuxu a shellu.
- [Omezení](limitations.html): co Lepton zatím neumí.
