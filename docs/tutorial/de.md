---
title: Tutorial
summary: Eine geführte Tour durch Lepton, vom ersten Start über die Shell, den Editor, USB-Geräte, Sound, Bluetooth, Upgrades und Firefox bis zum Desktop.
lang: de
name: Deutsch
toc: Auf dieser Seite
---

# Tutorial

Diese Tour führt Sie Schritt für Schritt durch Lepton: vom Herunterladen
über USB-Laufwerke, Sound, Bluetooth, das Upgrade auf eine neue Version
und Firefox bis zum letzten Schritt, dem Desktop. Jede Lektion enthält
Befehle zum Ausprobieren. Geben Sie sie genau so ein, wie sie dastehen,
und folgen Sie dann dem Link zur ausführlichen Anleitung.

Zeilen, die in den Beispielen mit `#` beginnen, sind Kommentare: Diese
geben Sie nicht ein. In Lepton listet `help` alle Befehle auf, und
`man COMMAND` zeigt die Handbuchseite eines Befehls (die es auch
[auf der Website](man.html) gibt). Außerdem gibt es eine kürzere Tour,
die Sie direkt im System machen können: `lepton-tutorial`
([ihre Lektionen](lepton-tutorial.html)).

## 1. Lepton starten

Lepton läuft in einer virtuellen Maschine (VM) auf Ihrem Mac (es ist für
Apple Silicon und andere 64-Bit-ARM-Rechner gebaut).

1. Laden Sie das ISO von der [Startseite](../#download) herunter.
2. Erstellen Sie in [UTM](https://mac.getutm.app/) eine neue VM:
   **Virtualize → Linux**, wählen Sie das ISO als Boot-Image und geben
   Sie ihr mindestens 2 GB Arbeitsspeicher (4 GB für Firefox).
3. Starten Sie sie. Nach wenigen Sekunden sehen Sie eine
   Eingabeaufforderung und sind als `root` angemeldet.

```sh
neofetch            # was Sie gerade ausführen
uname -a
ls /
```

Dies ist das **Live**-System: Es läuft vollständig im Arbeitsspeicher,
daher ist alles, was Sie tun, nach dem Beenden verloren. In der nächsten
Lektion wird es dauerhaft installiert.

Mehr: [Erste Schritte](getting-started.html).

## 2. Auf einer Festplatte installieren

1. Halten Sie die VM an und fügen Sie eine Festplatte hinzu:
   **Drives → New → VirtIO**, mindestens 4 GB.
2. Starten Sie die VM und führen Sie Folgendes aus:

   ```sh
   lepton-install
   ```

   Bestätigen Sie die Festplatte und legen Sie dann Ihr Konto an: einen
   Benutzernamen und ein Passwort. (Andere Systeme auf der Festplatte
   bleiben erhalten: Lepton bietet stattdessen eine leere Partition oder
   freien Speicherplatz an.)
3. Führen Sie `poweroff` aus, werfen Sie das ISO aus (**CD/DVD → Clear**)
   und starten Sie die VM erneut.
4. Melden Sie sich mit Ihrem Benutzernamen und Passwort an.

Die Festplatte hat jetzt zwei Partitionen: `LEPTON-OS`, das ist Lepton
selbst, und `LEPTON-DATA` mit Ihrem Home-Verzeichnis, Ihren Apps und
Ihren Einstellungen. Eine neue Version ersetzt nur die erste
(Lektion 17).

Mehr: [Auf einer Festplatte installieren](getting-started.html#install-to-a-disk).

## 3. Die Shell

Sie befinden sich in `lsh`, der Shell von Lepton. Sie funktioniert wie
zsh oder bash, mit Zeilenbearbeitung, Verlauf, Vervollständigung und
einem starship-Prompt.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # Pipes
sleep 30 &                  # ein Hintergrundjob
jobs
history | tail
```

Drücken Sie **Tab**, um Befehle und Dateinamen zu vervollständigen,
**↑** für den Verlauf und **C-r**, um ihn zu durchsuchen (wie mit fzf:
Geben Sie Teile eines Befehls ein, mit Enter holen Sie ihn zurück). Ihre
Aliase stammen aus Ihrer `~/.zshrc`.

Mehr: [Die Shell](shell.html).

## 4. Dateien und der Editor

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # der Editor
```

`le` ist ein Editor im Stil von Spacemacs: Sie beginnen im
Normalmodus. Drücken Sie `o`, um darunter eine neue Zeile zu öffnen,
tippen Sie etwas, drücken Sie **Esc** und dann `:wq`, um zu speichern
und zu beenden (oder **SPC f s**, um nur zu speichern). Auch `vi`,
`vim` und `emacs` starten ihn.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Mehr: [Der Editor](editor.html).

## 5. Mehr zum Editor

`le` kann, was Vim kann, und einiges von dem, was Spacemacs kann:

- **Makros**: `qa` nimmt auf, `q` beendet die Aufnahme, `@a` spielt ab
  (`100@a` hält an der letzten Zeile von selbst an). Sie werden
  gespeichert: Auch das nächste `le` kennt sie.
- **Visual block**: `C-v` markiert Spalten; mit `I` oder `A` schreiben
  Sie in allen Zeilen gleichzeitig, `d`, `y`, `p` schneiden Blöcke aus
  und fügen sie ein.
- **Register**: `"ayy` kopiert in Register a, `"ap` fügt es ein.
- **Marken**: `ma` markiert die Stelle, `'a` springt dorthin zurück.
- **Überall ersetzen**: `:%s/old/new/g` in der Datei; `SPC p R` im
  ganzen Projekt, mit Rückfrage bei jedem Treffer (`y`, `n`, `!` für
  alle); `SPC f S` speichert alle geänderten Dateien.
- **Maus und Einfügen**: Klicken bewegt den Cursor, Ziehen markiert, das
  Mausrad scrollt; Ctrl+Shift+V fügt genau das ein, was Sie kopiert
  haben.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # dann probieren Sie: gg C-v jj I# Esc
```

Mehr: [Bearbeiten in le](editing.html).

## 6. tmux

`tmux` teilt Ihren Bildschirm in Fenster und Bereiche auf, mit Ihrer
`~/.tmux.conf`. Das Präfix ist **C-t**.

```sh
tmux
```

Probieren Sie dann **C-t c** (ein neues Fenster: Es fragt nach einem
Namen), **C-t n** (das nächste), **C-t v** und **C-t s** (den Bereich
nebeneinander bzw. übereinander teilen) und **C-t d** zum Abkoppeln.
`tmux attach` holt die Sitzung zurück.

Mehr: [tmux](tmux.html).

## 7. Netzwerk und WLAN

Das Netzwerk der VM funktioniert von selbst.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # ein Webbrowser im Textmodus
```

Mit einem USB-WLAN-Adapter, den Sie an die VM durchreichen (das Menü
**USB** von UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # fragt nach dem Passwort
wifi
```

Mehr: [Netzwerk](networking.html), [WLAN](wifi.html).

## 8. git, GitHub und SSH

```sh
ssh-keygen                      # Ihr Schlüssel, ~/.ssh/id_ed25519
gh auth login                   # ein GitHub-Token
gh ssh-key add                  # Ihren Schlüssel hochladen
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

Mit `ssh you@server` melden Sie sich mit demselben Schlüssel an Ihren
eigenen Rechnern an.

Mehr: [git und GitHub](git.html), [SSH](ssh.html).

## 9. Elixir und Pakete

Die Befehle von Lepton sind in Elixir geschrieben, und Sie können eigene
schreiben.

```sh
iex                                           # Elixir, interaktiv (C-d oder exit zum Beenden)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Mehr: [Elixir](elixir.html), [Pakete](packages.html).

## 10. Dienste

`svc` hält Programme im Hintergrund am Laufen und startet sie beim
Booten.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c beendet das Mitverfolgen
sudo svc stop clock
```

Mehr: [Dienste](services.html).

## 11. Benutzer und sudo

Ihr Konto führt Verwaltungsbefehle mit `sudo` aus, das nach Ihrem
Passwort fragt.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # ein weiteres Konto, das sudo verwenden darf
sudo passwd sam
```

Mehr: [Benutzer und sudo](users.html).

## 12. USB-Geräte, Laufwerke und SD-Karten

Schließen Sie Geräte an den Mac an und reichen Sie sie über das Menü
**USB** von UTM an die VM durch. Hubs, Tastaturen und Mäuse
funktionieren, sobald sie erscheinen.

```sh
usb                         # die USB-Geräte als Baum aus Hubs und Ports
input                       # Tastaturen, Mäuse, Grafiktabletts
```

Ein USB-Stick oder eine SD-Karte wird innerhalb von ein, zwei Sekunden
unter `/media` eingehängt und bekommt ein Symbol auf dem Desktop
(Lektion 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # dann abziehen
```

Mehr: [USB-Geräte](usb.html), [Laufwerke und SD-Karten](storage.html).

## 13. Weitere Bildschirme

Geben Sie der VM einen zweiten Bildschirm (UTM: Fügen Sie ein
**Display** hinzu, dessen Karte `virtio-gpu-pci` ist, nicht
`virtio-ramfb`; siehe [Bildschirme](displays.html)). Der Desktop
erstreckt sich dann über beide. Dort listet `photon display` sie in
einem Terminalfenster auf, `photon display mirror` zeigt auf beiden
dasselbe Bild, und `photon display extend` macht sie wieder zu einem
gemeinsamen Desktop. **Alt+Shift+Right** verschiebt ein Fenster auf den
nächsten Bildschirm. Wirkt auf einem Bildschirm alles zu groß, verkleinert
`photon display scale 75 2` die Darstellung auf Bildschirm 2, und
`photon display scale 100 2` stellt sie wieder her.

Mehr: [Mehr als ein Bildschirm](displays.html).

## 14. Sound

Geben Sie der VM ein Audiogerät (UTM: **Sound**), dann:

```sh
sound test                  # drei Töne
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Auf dem Desktop funktionieren die Lautstärketasten, und der Lautsprecher
in der Taskleiste öffnet einen Lautstärkeregler.

Mehr: [Sound](sound.html).

## 15. Bluetooth

Mit einem USB-Bluetooth-Adapter, den Sie an die VM durchreichen, versetzen
Sie eine Tastatur, eine Maus oder einen Kopfhörer in den Kopplungsmodus,
dann:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # über Name oder Adresse
bluetooth
```

Beim ersten Mal wird dabei die Bluetooth-Unterstützung installiert (etwa
8 MB). Beim Koppeln einer Tastatur erscheint eine Zahl: Geben Sie sie
auf der Bluetooth-Tastatur ein und drücken Sie Enter. Gekoppelte
Kopfhörer werden zur Audioausgabe.

Auf dem Desktop erledigt die Bluetooth-Rune in der Taskleiste dasselbe.

Mehr: [Bluetooth](bluetooth.html).

## 16. Ihre Dotfiles

Lepton liest echte Konfigurationsdateien: Ihre `~/.zshrc`,
`~/.spacemacs`, `~/.tmux.conf`, Ihren starship-Prompt und Ihre
`~/.gitconfig`.

```sh
keys                        # alle geladenen Tastenkürzel
keys tmux
```

Mehr: [Ihre Dotfiles, angewendet](dotfiles.html).

## 17. Upgrade auf eine neue Version

Wenn eine neue Version erscheint:

1. Laden Sie das neue ISO herunter und wählen Sie es für das Laufwerk
   **CD/DVD** der VM.
2. Starten Sie die VM, melden Sie sich an und führen Sie
   `sudo lepton-install` aus. Es findet Ihr Lepton und aktualisiert es.
3. Führen Sie `sudo poweroff` aus, werfen Sie das ISO aus und starten Sie
   die VM.

Nur `LEPTON-OS` wird ersetzt: Ihre Dateien, Apps, Konten und
Einstellungen bleiben erhalten. Sie können auch direkt in Lepton mit
einem heruntergeladenen ISO aktualisieren:
`sudo lepton-install --iso lepton.iso`, dann `sudo reboot`.

Mehr: [Lepton aktualisieren](updating.html).

## 18. Firefox

Firefox läuft auf dem Desktop. Installieren Sie es jetzt (etwa 277 MB),
damit es bereitsteht, wenn Sie dort ankommen:

```sh
sudo app install firefox
```

Geben Sie der VM dafür 4 GB Arbeitsspeicher. Es spielt auch Videos und
Ton ab.

Mehr: [Firefox](firefox.html), [weitere Apps](apps.html).

## 19. Der Desktop

Der letzte Schritt: der grafische Desktop von Lepton, mit Taskleiste,
Symbolen und Startmenü. Sobald Sie dort sind:

- Doppelklicken Sie auf dem Desktop auf **Terminal** oder drücken Sie
  **Alt+Return**. Jeder Befehl dieser Tour funktioniert in seinen
  Fenstern.
- Doppelklicken Sie auf **Firefox** oder führen Sie
  `firefox https://trylepton.app` in einem Terminalfenster aus.
- Ziehen Sie Fenster an ihrer Titelleiste; mit **Alt+Tab** wechseln Sie
  zwischen ihnen.
- Unter **Start** (oder **C-Esc**) finden Sie die Apps. Die Taskleiste
  zeigt neben der Uhr die Lautstärke und, wenn die Hardware dafür
  vorhanden ist, WLAN und Bluetooth.
- **Print** speichert einen Screenshot in `~/Pictures`
  (**Super+Shift+3** auf einer Mac-Tastatur), ebenso `screenshot` in
  einem Terminalfenster.
- **Exit Desktop** im Startmenü führt zurück zur Konsole (ebenso
  **C-Alt-Backspace**); `sudo poweroff` schaltet Lepton dort aus.

[Der Desktop](desktop.html) enthält die vollständige Anleitung und das
schlichtere Aussehen, `photon`. Starten Sie jetzt den Desktop, im
Fenster der VM (nicht in einer SSH-Sitzung):

```sh
classic
```

## Wie geht es weiter?

- [Befehle](commands.html): alle Befehle und ihre Optionen.
- [Tastenkürzel](keybindings.html): die des Editors, von tmux und der
  Shell.
- [Einschränkungen](limitations.html): was Lepton noch nicht kann.
