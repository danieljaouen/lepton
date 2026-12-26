---
title: Handledning
summary: En guidad tur genom Lepton, från första uppstarten till skalet, redigeraren, USB-enheter, ljud, Bluetooth, uppgraderingar, Firefox och, sist, skrivbordet.
lang: sv
name: Svenska
toc: På den här sidan
---

# Handledning

Den här turen tar dig genom Lepton ett steg i taget, från nedladdningen
till USB-minnen, ljud, Bluetooth, uppgradering till en ny version,
Firefox och, som sista steg, skrivbordet. Varje lektion har kommandon
att prova. Skriv dem som de står och följ sedan länken till den
fullständiga guiden.

Rader som börjar med `#` i exemplen är kommentarer: dem skriver du inte.
I Lepton listar `help` alla kommandon och `man COMMAND` visar
kommandots manualsida (de finns också [på webbplatsen](man.html)). Det
finns även en kortare tur som du kan gå igenom i själva systemet:
`lepton-tutorial` ([dess lektioner](lepton-tutorial.html)).

## 1. Kör Lepton

Lepton körs i en virtuell maskin på din Mac (det är byggt för Apple
silicon och andra 64-bitars ARM-datorer).

1. Ladda ner ISO-filen från [startsidan](../#download).
2. Skapa en ny VM i [UTM](https://mac.getutm.app/): **Virtualize →
   Linux**, välj ISO-filen som startavbild och ge den 2 GB minne eller
   mer (4 GB för Firefox).
3. Starta den. Efter några sekunder ser du en prompt och är inloggad som
   `root`.

```sh
neofetch            # vad du kör
uname -a
ls /
```

Det här är **live**-systemet: det körs helt i minnet, så allt du gör
försvinner när det stängs av. Nästa lektion gör det beständigt.

Mer: [Kom igång](getting-started.html).

## 2. Installera på en disk

1. Stoppa VM:en och lägg till en disk: **Drives → New → VirtIO**, 4 GB
   eller mer.
2. Starta VM:en och kör:

   ```sh
   lepton-install
   ```

   Bekräfta disken och skapa sedan ditt konto: ett användarnamn och ett
   lösenord. (Finns andra system på disken behålls de: Lepton erbjuder i
   stället en tom partition eller ledigt utrymme.)
3. `poweroff`, mata ut ISO-filen (**CD/DVD → Clear**) och starta VM:en
   igen.
4. Logga in med ditt användarnamn och lösenord.

Disken har nu två partitioner: `LEPTON-OS`, som är Lepton självt, och
`LEPTON-DATA`, som rymmer din hemkatalog, dina appar och dina
inställningar. En ny version ersätter bara den första (lektion 17).

Mer: [Installera på en disk](getting-started.html#install-to-a-disk).

## 3. Skalet

Du är i `lsh`, Leptons skal. Det fungerar som zsh eller bash, med
radredigering, historik, komplettering och en starship-prompt.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # rör (pipes)
sleep 30 &                  # ett bakgrundsjobb
jobs
history | tail
```

Tryck på **Tab** för att komplettera kommandon och filnamn, **↑** för
historiken och **C-r** för att söka i den (som fzf: skriv delar av ett
kommando, Enter tar tillbaka det). Dina alias kommer från din
`~/.zshrc`.

Mer: [Skalet](shell.html).

## 4. Filer och redigeraren

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # redigeraren
```

`le` är en redigerare i Spacemacs-stil: du börjar i normalläget. Tryck
på `o` för att öppna en rad nedanför, skriv något, tryck på **Esc** och
sedan `:wq` för att spara och avsluta (eller **SPC f s** för att spara).
`vi`, `vim` och `emacs` startar den också.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Mer: [Redigeraren](editor.html).

## 5. Mer om redigeraren

`le` gör det Vim gör, och några saker som Spacemacs gör:

- **Makron**: `qa` spelar in, `q` stoppar, `@a` spelar upp (`100@a`
  stannar av sig själv vid sista raden). De sparas: nästa `le` har dem
  också.
- **Visual block**: `C-v` markerar kolumner; med `I` eller `A` skriver
  du på varje rad samtidigt, `d`, `y`, `p` klipper ut och klistrar in
  block.
- **Register**: `"ayy` kopierar till register a, `"ap` klistrar in det.
- **Märken**: `ma` märker platsen, `'a` går tillbaka dit.
- **Ersätt överallt**: `:%s/old/new/g` i filen; `SPC p R` i hela
  projektet, med en fråga vid varje träff (`y`, `n`, `!` för alla);
  `SPC f S` sparar alla ändrade filer.
- **Mus och inklistring**: klicka för att flytta, dra för att markera,
  hjulet rullar; Ctrl+Shift+V klistrar in exakt det du kopierade.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # prova sedan: gg C-v jj I# Esc
```

Mer: [Redigera i le](editing.html).

## 6. tmux

`tmux` delar upp skärmen i fönster och paneler, med din
`~/.tmux.conf`. Prefixet är **C-t**.

```sh
tmux
```

Prova sedan **C-t c** (ett nytt fönster: det frågar efter ett namn),
**C-t n** (nästa), **C-t v** och **C-t s** (dela panelen sida vid sida
eller ovanför och under varandra) och **C-t d** för att koppla från.
`tmux attach` tar tillbaka det.

Mer: [tmux](tmux.html).

## 7. Nätverket och Wi-Fi

VM:ens nätverk fungerar av sig självt.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # en textbaserad webbläsare
```

Med en USB-Wi-Fi-adapter som skickats vidare till VM:en (UTM:s
**USB**-meny):

```sh
wifi scan
sudo wifi connect MyNetwork     # frågar efter lösenordet
wifi
```

Mer: [Nätverk](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub och SSH

```sh
ssh-keygen                      # din nyckel, ~/.ssh/id_ed25519
gh auth login                   # en GitHub-token
gh ssh-key add                  # ladda upp din nyckel
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` loggar in på dina egna datorer med samma nyckel.

Mer: [git och GitHub](git.html), [SSH](ssh.html).

## 9. Elixir och paket

Leptons kommandon är skrivna i Elixir, och du kan skriva dina egna.

```sh
iex                                           # Elixir, interaktivt (C-d eller exit för att avsluta)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Mer: [Elixir](elixir.html), [Paket](packages.html).

## 10. Tjänster

`svc` håller program igång i bakgrunden och startar dem vid uppstart.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c för att sluta följa
sudo svc stop clock
```

Mer: [Tjänster](services.html).

## 11. Användare och sudo

Ditt konto kör administrativa kommandon med `sudo`, som frågar efter
ditt lösenord.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # ett konto till, som får använda sudo
sudo passwd sam
```

Mer: [Användare och sudo](users.html).

## 12. USB-enheter, diskar och SD-kort

Anslut enheter till din Mac och skicka dem vidare till VM:en från UTM:s
**USB**-meny. Hubbar, tangentbord och möss fungerar så fort de dyker
upp.

```sh
usb                         # USB-enheterna, som ett träd av hubbar och portar
input                       # tangentbord, möss, ritplattor
```

Ett USB-minne eller SD-kort monteras under `/media` inom en sekund
eller två och får en ikon på skrivbordet (lektion 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # dra sedan ut det
```

Mer: [USB-enheter](usb.html), [Diskar och SD-kort](storage.html).

## 13. Fler skärmar

Ge VM:en en andra skärm (UTM: lägg till en **Display** vars kort är
`virtio-gpu-pci`, inte `virtio-ramfb`; se [skärmar](displays.html)).
Skrivbordet sträcker sig då över båda. Där listar `photon display` dem
i ett terminalfönster, `photon display mirror` visar samma bild på båda
och `photon display extend` gör dem till ett skrivbord igen.
**Alt+Shift+Right** flyttar ett fönster till nästa skärm. Ser allt för
stort ut på en av dem gör `photon display scale 75 2` det mindre på
skärm 2, och `photon display scale 100 2` återställer det.

Mer: [Mer än en skärm](displays.html).

## 14. Ljud

Ge VM:en en ljudenhet (UTM: **Sound**) och sedan:

```sh
sound test                  # tre toner
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

På skrivbordet fungerar volymtangenterna, och högtalaren i
aktivitetsfältet öppnar en volymkontroll.

Mer: [Ljud](sound.html).

## 15. Bluetooth

Med en USB-Bluetooth-adapter som skickats vidare till VM:en sätter du
ett tangentbord, en mus eller ett par hörlurar i parkopplingsläge, och
sedan:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # med namn eller adress
bluetooth
```

Första gången installerar det här stöd för Bluetooth (cirka 8 MB). När
du parkopplar ett tangentbord visas en siffra: skriv den på
Bluetooth-tangentbordet och tryck på Enter. Parkopplade hörlurar blir
där ljudet spelas upp.

På skrivbordet gör Bluetooth-runan i aktivitetsfältet samma saker.

Mer: [Bluetooth](bluetooth.html).

## 16. Dina dotfiles

Lepton läser riktiga konfigurationsfiler: din `~/.zshrc`, `~/.spacemacs`,
`~/.tmux.conf`, starship-prompt och `~/.gitconfig`.

```sh
keys                        # alla kortkommandon som lästes in
keys tmux
```

Mer: [Dina dotfiles, tillämpade](dotfiles.html).

## 17. Uppgradera till en ny version

När en ny version kommer ut:

1. Ladda ner den nya ISO-filen och välj den för VM:ens **CD/DVD**-enhet.
2. Starta VM:en, logga in och kör `sudo lepton-install`. Det hittar ditt
   Lepton och uppgraderar det.
3. `sudo poweroff`, mata ut ISO-filen och starta VM:en.

Bara `LEPTON-OS` ersätts: dina filer, appar, konton och inställningar
finns kvar. Du kan också uppgradera inifrån Lepton med en nedladdad
ISO-fil: `sudo lepton-install --iso lepton.iso` och sedan
`sudo reboot`.

Mer: [Uppdatera Lepton](updating.html).

## 18. Firefox

Firefox körs på skrivbordet. Installera det nu (cirka 277 MB), så att
det är redo när du kommer dit:

```sh
sudo app install firefox
```

Ge VM:en 4 GB minne för det. Det spelar också upp video och ljud.

Mer: [Firefox](firefox.html), [andra appar](apps.html).

## 19. Skrivbordet

Sista steget: Leptons grafiska skrivbord, med ett aktivitetsfält, ikoner
och en Start-meny. När du väl är där:

- Dubbelklicka på **Terminal** på skrivbordet eller tryck på
  **Alt+Return**. Alla kommandon i den här turen fungerar i dess
  fönster.
- Dubbelklicka på **Firefox**, eller kör `firefox https://trylepton.app`
  i ett terminalfönster.
- Dra fönster i namnlisten; **Alt+Tab** växlar mellan dem.
- **Start** (eller **C-Esc**) har apparna. Aktivitetsfältet har volymen,
  och Wi-Fi och Bluetooth när det finns hårdvara för dem, bredvid
  klockan.
- **Print** sparar en skärmbild i `~/Pictures` (**Super+Shift+3** på ett
  Mac-tangentbord), och det gör `screenshot` i ett terminalfönster
  också.
- **Exit Desktop** i Start-menyn går tillbaka till konsolen (det gör
  **C-Alt-Backspace** också); `sudo poweroff` där stänger av Lepton.

[Skrivbordet](desktop.html) har den fullständiga guiden, och det enklare
utseendet, `photon`. Starta nu skrivbordet, från VM:ens fönster (inte en
SSH-session):

```sh
classic
```

## Vidare härifrån

- [Kommandon](commands.html): alla kommandon och deras alternativ.
- [Kortkommandon](keybindings.html): redigerarens, tmux och skalets.
- [Begränsningar](limitations.html): vad Lepton inte gör än.
