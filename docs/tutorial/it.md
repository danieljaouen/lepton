---
title: Tutorial
summary: Una visita guidata di Lepton, dal primo avvio alla shell, all’editor, ai dispositivi USB, all’audio, al Bluetooth, agli aggiornamenti, a Firefox e, per finire, al desktop.
lang: it
name: Italiano
toc: In questa pagina
---

# Tutorial

Questa visita ti guida attraverso Lepton un passo alla volta: dal
download alle chiavette USB, all’audio, al Bluetooth, all’aggiornamento
a una nuova versione, a Firefox e, come ultimo passo, al desktop. Ogni
lezione ha dei comandi da provare. Scrivili così come sono, poi segui il
link alla guida completa.

Negli esempi, le righe che iniziano con `#` sono commenti: non devi
scriverle. In Lepton, `help` elenca tutti i comandi e `man COMMAND`
mostra la pagina di manuale di un comando (le trovi anche
[sul sito](man.html)). C’è anche una visita più breve che puoi fare
dentro il sistema stesso: `lepton-tutorial`
([le sue lezioni](lepton-tutorial.html)).

## 1. Avvia Lepton

Lepton funziona in una macchina virtuale sul tuo Mac (è pensato per
Apple silicon e per le altre macchine ARM a 64 bit).

1. Scarica l’ISO dalla [pagina principale](../#download).
2. In [UTM](https://mac.getutm.app/), crea una nuova macchina virtuale:
   **Virtualize → Linux**, scegli l’ISO come immagine di avvio e
   assegnale almeno 2 GB di memoria (4 GB per Firefox).
3. Avviala. Dopo qualche secondo sei al prompt, con l’accesso già fatto
   come `root`.

```sh
neofetch            # cosa stai usando
uname -a
ls /
```

Questo è il sistema **live**: funziona interamente in memoria, quindi
tutto quello che fai si perde quando si spegne. La prossima lezione lo
rende permanente.

Altro: [Primi passi](getting-started.html).

## 2. Installalo su un disco

1. Spegni la macchina virtuale e aggiungi un disco:
   **Drives → New → VirtIO**, da 4 GB o più.
2. Avvia la macchina virtuale ed esegui:

   ```sh
   lepton-install
   ```

   Conferma il disco, poi crea il tuo account: un nome utente e una
   password. (Un disco che contiene altri sistemi li conserva: Lepton
   propone invece una partizione vuota o lo spazio libero.)
3. `poweroff`, espelli l’ISO (**CD/DVD → Clear**) e riavvia la macchina
   virtuale.
4. Accedi con il tuo nome utente e la tua password.

Ora il disco ha due partizioni: `LEPTON-OS`, che è Lepton stesso, e
`LEPTON-DATA`, che contiene la tua home, le tue app e le tue
impostazioni. Una nuova versione sostituisce solo la prima (lezione 17).

Altro: [Installare su un disco](getting-started.html#install-to-a-disk).

## 3. La shell

Sei in `lsh`, la shell di Lepton. Funziona come zsh o bash, con modifica
della riga, cronologia, completamento e un prompt starship.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # pipe
sleep 30 &                  # un job in background
jobs
history | tail
```

Premi **Tab** per completare comandi e nomi di file, **↑** per la
cronologia e **C-r** per cercarci dentro (come fzf: scrivi parti di un
comando, Invio lo richiama). I tuoi alias vengono dal tuo `~/.zshrc`.

Altro: [La shell](shell.html).

## 4. I file e l’editor

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # l’editor
```

`le` è un editor in stile Spacemacs: si parte in modalità normale. Premi
`o` per aprire una riga sotto, scrivi qualcosa, premi **Esc**, poi `:wq`
per salvare e uscire (oppure **SPC f s** per salvare). Anche `vi`, `vim`
ed `emacs` lo avviano.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Altro: [L’editor](editor.html).

## 5. Ancora sull’editor

`le` fa quello che fa Vim, più alcune cose di Spacemacs:

- **Macro**: `qa` registra, `q` ferma, `@a` riproduce (`100@a` si ferma
  da solo all’ultima riga). Vengono salvate: il prossimo `le` le ha
  ancora.
- **Visual block**: `C-v` seleziona colonne; `I` o `A` scrive su tutte
  le righe insieme, `d`, `y`, `p` tagliano e incollano blocchi.
- **Registri**: `"ayy` copia nel registro a, `"ap` lo incolla.
- **Segni**: `ma` segna il punto, `'a` ci torna.
- **Sostituisci ovunque**: `:%s/old/new/g` nel file; `SPC p R` in tutto
  il progetto, chiedendo a ogni occorrenza (`y`, `n`, `!` per tutte);
  `SPC f S` salva tutti i file modificati.
- **Mouse e incolla**: fai clic per spostarti, trascina per selezionare,
  la rotellina scorre; Ctrl+Shift+V incolla esattamente quello che hai
  copiato.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # poi prova: gg C-v jj I# Esc
```

Altro: [Modificare testo in le](editing.html).

## 6. tmux

`tmux` divide lo schermo in finestre e riquadri, con il tuo
`~/.tmux.conf`. Il prefisso è **C-t**.

```sh
tmux
```

Poi prova **C-t c** (una nuova finestra: ti chiede un nome), **C-t n**
(la successiva), **C-t v** e **C-t s** (dividono il riquadro affiancato
oppure sopra e sotto) e **C-t d** per staccarti. `tmux attach` lo
riporta indietro.

Altro: [tmux](tmux.html).

## 7. La rete e il Wi-Fi

La rete della macchina virtuale funziona da sola.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # un browser web testuale
```

Con un adattatore Wi-Fi USB collegato alla macchina virtuale (menu
**USB** di UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # chiede la passphrase
wifi
```

Altro: [Rete](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub e SSH

```sh
ssh-keygen                      # la tua chiave, ~/.ssh/id_ed25519
gh auth login                   # un token GitHub
gh ssh-key add                  # carica la tua chiave
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` ti fa accedere alle tue macchine con la stessa chiave.

Altro: [git e GitHub](git.html), [SSH](ssh.html).

## 9. Elixir e i pacchetti

I comandi di Lepton sono scritti in Elixir, e puoi scriverne di tuoi.

```sh
iex                                           # Elixir, interattivo (C-d o exit per uscire)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Altro: [Elixir](elixir.html), [Pacchetti](packages.html).

## 10. I servizi

`svc` mantiene i programmi in esecuzione in background e li avvia
all’accensione.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c per smettere di seguire
sudo svc stop clock
```

Altro: [Servizi](services.html).

## 11. Utenti e sudo

Il tuo account esegue i comandi di amministrazione con `sudo`, che ti
chiede la password.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # un altro account, che può usare sudo
sudo passwd sam
```

Altro: [Utenti e sudo](users.html).

## 12. Dispositivi USB, dischi e schede SD

Collega i dispositivi al Mac e passali alla macchina virtuale dal menu
**USB** di UTM. Hub, tastiere e mouse funzionano non appena compaiono.

```sh
usb                         # i dispositivi USB, come albero di hub e porte
input                       # tastiere, mouse, tavolette
```

Una chiavetta USB o una scheda SD viene montata sotto `/media` in un
secondo o due, e ottiene un’icona sul desktop (lezione 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # poi scollegala
```

Altro: [Dispositivi USB](usb.html), [Dischi e schede SD](storage.html).

## 13. Più schermi

Dai alla macchina virtuale un secondo schermo (UTM: aggiungi un
**Display** la cui scheda sia `virtio-gpu-pci`, non `virtio-ramfb`;
vedi [schermi](displays.html)). Il desktop si estende su entrambi. Lì,
in una finestra di terminale, `photon display` li elenca,
`photon display mirror` mostra la stessa immagine su entrambi e
`photon display extend` li riunisce in un unico desktop.
**Alt+Shift+Right** sposta una finestra sullo schermo successivo. Se su
uno schermo tutto sembra troppo grande, `photon display scale 75 2`
rimpicciolisce sullo schermo 2, e `photon display scale 100 2` lo
riporta com’era.

Altro: [Più di uno schermo](displays.html).

## 14. L’audio

Dai alla macchina virtuale un dispositivo audio (UTM: **Sound**), poi:

```sh
sound test                  # tre note
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Sul desktop funzionano i tasti del volume, e l’altoparlante della barra
delle applicazioni apre un controllo del volume.

Altro: [Audio](sound.html).

## 15. Bluetooth

Con un adattatore Bluetooth USB collegato alla macchina virtuale, metti
una tastiera, un mouse o delle cuffie in modalità di abbinamento, poi:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # per nome o indirizzo
bluetooth
```

La prima volta, questo installa il supporto Bluetooth (circa 8 MB).
Abbinando una tastiera compare un numero: scrivilo sulla tastiera
Bluetooth e premi Invio. Le cuffie abbinate diventano il punto in cui
viene riprodotto l’audio.

Sul desktop, la runa Bluetooth nella barra delle applicazioni fa le
stesse cose.

Altro: [Bluetooth](bluetooth.html).

## 16. I tuoi dotfile

Lepton legge veri file di configurazione: il tuo `~/.zshrc`,
`~/.spacemacs`, `~/.tmux.conf`, il prompt starship e `~/.gitconfig`.

```sh
keys                        # tutte le scorciatoie da tastiera caricate
keys tmux
```

Altro: [I tuoi dotfile, applicati](dotfiles.html).

## 17. Aggiorna a una nuova versione

Quando esce una nuova versione:

1. Scarica la nuova ISO e sceglila per l’unità **CD/DVD** della macchina
   virtuale.
2. Avvia la macchina virtuale, accedi ed esegui `sudo lepton-install`.
   Trova il tuo Lepton e lo aggiorna.
3. `sudo poweroff`, espelli l’ISO e avvia la macchina virtuale.

Viene sostituita solo `LEPTON-OS`: i tuoi file, le app, gli account e le
impostazioni restano. Puoi anche aggiornare dall’interno di Lepton con
una ISO scaricata: `sudo lepton-install --iso lepton.iso`, poi
`sudo reboot`.

Altro: [Aggiornare Lepton](updating.html).

## 18. Firefox

Firefox funziona sul desktop. Installalo adesso (circa 277 MB), così
sarà pronto quando ci arriverai:

```sh
sudo app install firefox
```

Assegna 4 GB di memoria alla macchina virtuale. Riproduce anche video e
audio.

Altro: [Firefox](firefox.html), [altre app](apps.html).

## 19. Il desktop

L’ultimo passo: il desktop grafico di Lepton, con una barra delle
applicazioni, le icone e un menu Start. Una volta lì:

- Fai doppio clic su **Terminal** sul desktop, oppure premi
  **Alt+Return**. Tutti i comandi di questa visita funzionano nelle sue
  finestre.
- Fai doppio clic su **Firefox**, oppure esegui
  `firefox https://trylepton.app` in una finestra di terminale.
- Trascina le finestre dalla barra del titolo; **Alt+Tab** passa
  dall’una all’altra.
- **Start** (o **C-Esc**) contiene le app. La barra delle applicazioni
  ha il volume e, quando c’è l’hardware, Wi-Fi e Bluetooth, accanto
  all’orologio.
- **Print** salva uno screenshot in `~/Pictures` (**Super+Shift+3** su
  una tastiera Mac), e lo stesso fa `screenshot` in una finestra di
  terminale.
- **Exit Desktop** nel menu Start torna alla console (come
  **C-Alt-Backspace**); lì `sudo poweroff` spegne Lepton.

[Il desktop](desktop.html) contiene la guida completa e l’aspetto più
semplice, `photon`. Ora avvia il desktop dalla finestra della macchina
virtuale (non da una sessione SSH):

```sh
classic
```

## Dove andare ora

- [Comandi](commands.html): tutti i comandi e le loro opzioni.
- [Scorciatoie da tastiera](keybindings.html): quelle dell’editor, di
  tmux e della shell.
- [Limitazioni](limitations.html): cosa Lepton non fa ancora.
