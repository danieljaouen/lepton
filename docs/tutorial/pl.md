---
title: Samouczek
summary: Przewodnik po Leptonie, od pierwszego uruchomienia przez powłokę, edytor, urządzenia USB, dźwięk, Bluetooth, aktualizacje i Firefoksa aż po pulpit.
lang: pl
name: Polski
toc: Na tej stronie
---

# Samouczek

Ten przewodnik prowadzi cię przez Leptona krok po kroku: od pobrania,
przez dyski USB, dźwięk, Bluetooth, aktualizację do nowego wydania
i Firefoksa, aż po ostatni krok, czyli pulpit. Każda lekcja zawiera
polecenia do wypróbowania. Wpisz je dokładnie tak, jak są podane,
a potem otwórz link do pełnego przewodnika.

Wiersze zaczynające się od `#` w przykładach to komentarze: nie wpisuj
ich. W Leptonie `help` wyświetla listę wszystkich poleceń, a
`man COMMAND` pokazuje stronę podręcznika polecenia (znajdziesz je też
[w serwisie](man.html)). Jest też krótszy przewodnik, który możesz
przejść w samym systemie: `lepton-tutorial`
([jego lekcje](lepton-tutorial.html)).

## 1. Uruchom Leptona

Lepton działa w maszynie wirtualnej na twoim Macu (jest zbudowany dla
komputerów z Apple silicon i innych 64-bitowych komputerów ARM).

1. Pobierz obraz ISO ze [strony głównej](../#download).
2. W [UTM](https://mac.getutm.app/) utwórz nową maszynę wirtualną:
   **Virtualize → Linux**, wybierz ISO jako obraz rozruchowy i przydziel
   jej co najmniej 2 GB pamięci (4 GB dla Firefoksa).
3. Uruchom ją. Po kilku sekundach pojawi się znak zachęty, a
   zalogowanym użytkownikiem będzie `root`.

```sh
neofetch            # na czym pracujesz
uname -a
ls /
```

To jest system **live**: działa w całości w pamięci, więc wszystko, co
zrobisz, znika po jego zatrzymaniu. W następnej lekcji zainstalujesz go
na stałe.

Więcej: [Pierwsze kroki](getting-started.html).

## 2. Zainstaluj go na dysku

1. Zatrzymaj maszynę wirtualną i dodaj dysk: **Drives → New → VirtIO**,
   co najmniej 4 GB.
2. Uruchom maszynę wirtualną i wykonaj:

   ```sh
   lepton-install
   ```

   Potwierdź wybór dysku, a następnie utwórz konto: nazwę użytkownika
   i hasło. (Jeśli na dysku są inne systemy, pozostaną na nim: Lepton
   zaproponuje wtedy pustą partycję lub wolne miejsce).
3. Wykonaj `poweroff`, wysuń ISO (**CD/DVD → Clear**) i ponownie uruchom
   maszynę wirtualną.
4. Zaloguj się, podając nazwę użytkownika i hasło.

Dysk ma teraz dwie partycje: `LEPTON-OS`, czyli sam Lepton, oraz
`LEPTON-DATA`, na której są twój katalog domowy, aplikacje i ustawienia.
Nowe wydanie zastępuje tylko pierwszą z nich (lekcja 17).

Więcej: [Instalacja na dysku](getting-started.html#install-to-a-disk).

## 3. Powłoka

Pracujesz w `lsh`, powłoce Leptona. Działa jak zsh czy bash: ma edycję
wiersza, historię, uzupełnianie i znak zachęty starship.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # potoki
sleep 30 &                  # zadanie w tle
jobs
history | tail
```

Naciśnij **Tab**, aby uzupełniać polecenia i nazwy plików, **↑**, aby
przeglądać historię, i **C-r**, aby ją przeszukiwać (jak w fzf: wpisz
fragmenty polecenia, a Enter je przywróci). Twoje aliasy pochodzą
z pliku `~/.zshrc`.

Więcej: [Powłoka](shell.html).

## 4. Pliki i edytor

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # edytor
```

`le` to edytor w stylu Spacemacsa: zaczynasz w trybie normalnym.
Naciśnij `o`, aby otworzyć nowy wiersz poniżej, wpisz coś, naciśnij
**Esc**, a potem `:wq`, aby zapisać i wyjść (albo **SPC f s**, aby tylko
zapisać). `vi`, `vim` i `emacs` też go uruchamiają.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Więcej: [Edytor](editor.html).

## 5. Więcej o edytorze

`le` robi to, co Vim, i kilka rzeczy, które robi Spacemacs:

- **Makra**: `qa` nagrywa, `q` kończy nagrywanie, `@a` odtwarza (`100@a`
  samo zatrzymuje się na ostatnim wierszu). Makra są zapisywane: przy
  następnym uruchomieniu `le` też będą dostępne.
- **Visual block**: `C-v` zaznacza kolumny; `I` lub `A` wpisuje tekst we
  wszystkich wierszach naraz, a `d`, `y`, `p` wycinają i wklejają bloki.
- **Rejestry**: `"ayy` kopiuje do rejestru a, `"ap` wkleja jego
  zawartość.
- **Znaczniki**: `ma` zaznacza miejsce, `'a` do niego wraca.
- **Zamiana wszędzie**: `:%s/old/new/g` w pliku; `SPC p R` w całym
  projekcie, z pytaniem przy każdym dopasowaniu (`y`, `n`, `!` dla
  wszystkich); `SPC f S` zapisuje wszystkie zmienione pliki.
- **Mysz i wklejanie**: kliknij, aby przesunąć kursor, przeciągnij, aby
  zaznaczyć, kółko przewija; Ctrl+Shift+V wkleja dokładnie to, co
  zostało skopiowane.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # potem wypróbuj: gg C-v jj I# Esc
```

Więcej: [Edycja w le](editing.html).

## 6. tmux

`tmux` dzieli ekran na okna i panele, korzystając z twojego pliku
`~/.tmux.conf`. Prefiks to **C-t**.

```sh
tmux
```

Następnie wypróbuj **C-t c** (nowe okno: tmux zapyta o nazwę), **C-t n**
(następne okno), **C-t v** i **C-t s** (podział panelu na dwa obok
siebie albo jeden nad drugim) oraz **C-t d**, aby się odłączyć.
`tmux attach` przywraca sesję.

Więcej: [tmux](tmux.html).

## 7. Sieć i Wi-Fi

Sieć maszyny wirtualnej działa sama.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # tekstowa przeglądarka WWW
```

Gdy do maszyny wirtualnej jest przekazana karta Wi-Fi na USB (menu
**USB** w UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # pyta o hasło sieci
wifi
```

Więcej: [Sieć](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub i SSH

```sh
ssh-keygen                      # twój klucz, ~/.ssh/id_ed25519
gh auth login                   # token GitHuba
gh ssh-key add                  # wyślij swój klucz
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` loguje cię tym samym kluczem na twoje własne komputery.

Więcej: [git i GitHub](git.html), [SSH](ssh.html).

## 9. Elixir i pakiety

Polecenia Leptona są napisane w Elixirze, a ty możesz pisać własne.

```sh
iex                                           # Elixir interaktywnie (C-d lub exit, aby wyjść)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Więcej: [Elixir](elixir.html), [Pakiety](packages.html).

## 10. Usługi

`svc` utrzymuje programy uruchomione w tle i uruchamia je podczas startu
systemu.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c kończy śledzenie
sudo svc stop clock
```

Więcej: [Usługi](services.html).

## 11. Użytkownicy i sudo

Na swoim koncie wykonujesz polecenia administracyjne przez `sudo`, które
pyta o twoje hasło.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # kolejne konto, które może używać sudo
sudo passwd sam
```

Więcej: [Użytkownicy i sudo](users.html).

## 12. Urządzenia USB, dyski i karty SD

Podłącz urządzenia do Maca i przekaż je do maszyny wirtualnej z menu
**USB** w UTM. Koncentratory, klawiatury i myszy działają, gdy tylko się
pojawią.

```sh
usb                         # urządzenia USB jako drzewo koncentratorów i portów
input                       # klawiatury, myszy, tablety
```

Pendrive lub karta SD zostaje zamontowana w `/media` w ciągu sekundy lub
dwóch i dostaje ikonę na pulpicie (lekcja 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # potem wyjmij nośnik
```

Więcej: [Urządzenia USB](usb.html), [Dyski i karty SD](storage.html).

## 13. Więcej ekranów

Daj maszynie wirtualnej drugi ekran (UTM: dodaj **Display** z kartą
`virtio-gpu-pci`, nie `virtio-ramfb`; zobacz [ekrany](displays.html)).
Pulpit rozciąga się na oba. Tam, w oknie terminala, `photon display`
wyświetla ich listę, `photon display mirror` pokazuje ten sam obraz na
obu, a `photon display extend` znów robi z nich jeden pulpit.
**Alt+Shift+Right** przenosi okno na następny ekran. Jeśli na jednym
z nich wszystko wygląda na zbyt duże, `photon display scale 75 2`
zmniejsza elementy na ekranie 2, a `photon display scale 100 2`
przywraca poprzedni rozmiar.

Więcej: [Więcej niż jeden ekran](displays.html).

## 14. Dźwięk

Dodaj do maszyny wirtualnej urządzenie dźwiękowe (UTM: **Sound**),
a następnie:

```sh
sound test                  # trzy nuty
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Na pulpicie działają klawisze głośności, a ikona głośnika na pasku zadań
otwiera regulację głośności.

Więcej: [Dźwięk](sound.html).

## 15. Bluetooth

Gdy do maszyny wirtualnej jest przekazany adapter Bluetooth na USB,
przełącz klawiaturę, mysz lub słuchawki w tryb parowania, a następnie:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # po nazwie lub adresie
bluetooth
```

Za pierwszym razem zostanie zainstalowana obsługa Bluetooth (około
8 MB). Podczas parowania klawiatury pojawi się liczba: wpisz ją na
klawiaturze Bluetooth i naciśnij Enter. Po sparowaniu słuchawek dźwięk
jest odtwarzany w nich.

Na pulpicie runa Bluetooth na pasku zadań robi to samo.

Więcej: [Bluetooth](bluetooth.html).

## 16. Twoje dotfiles

Lepton odczytuje prawdziwe pliki konfiguracyjne: twoje `~/.zshrc`,
`~/.spacemacs`, `~/.tmux.conf`, znak zachęty starship i `~/.gitconfig`.

```sh
keys                        # wszystkie wczytane skróty klawiszowe
keys tmux
```

Więcej: [Twoje dotfiles w działaniu](dotfiles.html).

## 17. Zaktualizuj do nowego wydania

Gdy pojawi się nowe wydanie:

1. Pobierz nowy obraz ISO i wybierz go dla napędu **CD/DVD** maszyny
   wirtualnej.
2. Uruchom maszynę wirtualną, zaloguj się i wykonaj
   `sudo lepton-install`. Program znajdzie twojego Leptona
   i zaktualizuje go.
3. Wykonaj `sudo poweroff`, wysuń ISO i uruchom maszynę wirtualną.

Zastępowana jest tylko partycja `LEPTON-OS`: twoje pliki, aplikacje,
konta i ustawienia pozostają. Możesz też zaktualizować system z poziomu
Leptona, używając pobranego obrazu ISO:
`sudo lepton-install --iso lepton.iso`, a potem `sudo reboot`.

Więcej: [Aktualizacja Leptona](updating.html).

## 18. Firefox

Firefox działa na pulpicie. Zainstaluj go teraz (około 277 MB), żeby był
gotowy, gdy tam dotrzesz:

```sh
sudo app install firefox
```

Przydziel maszynie wirtualnej 4 GB pamięci. Firefox odtwarza też wideo
i dźwięk.

Więcej: [Firefox](firefox.html), [inne aplikacje](apps.html).

## 19. Pulpit

Ostatni krok: graficzny pulpit Leptona z paskiem zadań, ikonami i menu
Start. Gdy już tam będziesz:

- Kliknij dwukrotnie **Terminal** na pulpicie albo naciśnij
  **Alt+Return**. Każde polecenie z tego przewodnika działa w jego
  oknach.
- Kliknij dwukrotnie **Firefox** albo wykonaj
  `firefox https://trylepton.app` w oknie terminala.
- Przeciągaj okna za paski tytułu; **Alt+Tab** przełącza między nimi.
- W **Start** (lub **C-Esc**) są aplikacje. Na pasku zadań obok zegara
  jest głośność, a także Wi-Fi i Bluetooth, gdy jest do nich sprzęt.
- **Print** zapisuje zrzut ekranu w `~/Pictures` (**Super+Shift+3** na
  klawiaturze Maca); to samo robi `screenshot` w oknie terminala.
- **Exit Desktop** w menu Start wraca do konsoli (tak samo
  **C-Alt-Backspace**); tam `sudo poweroff` wyłącza Leptona.

[Pulpit](desktop.html) zawiera pełny przewodnik oraz prostszy wygląd,
`photon`. Teraz uruchom pulpit z okna maszyny wirtualnej (nie z sesji
SSH):

```sh
classic
```

## Co dalej

- [Polecenia](commands.html): wszystkie polecenia i ich opcje.
- [Skróty klawiszowe](keybindings.html): edytora, tmuxa i powłoki.
- [Ograniczenia](limitations.html): czego Lepton jeszcze nie potrafi.
