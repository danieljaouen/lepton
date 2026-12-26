---
title: Tutoriel
summary: Une visite guidée de Lepton, du premier démarrage au shell, à l’éditeur, aux périphériques USB, au son, au Bluetooth, aux mises à niveau, à Firefox et, pour finir, au bureau.
lang: fr
name: Français
toc: Sur cette page
---

# Tutoriel

Cette visite vous fait découvrir Lepton pas à pas, du téléchargement
jusqu’aux clés USB, au son, au Bluetooth, à la mise à niveau vers une
nouvelle version, à Firefox et, en dernière étape, au bureau. Chaque
leçon propose des commandes à essayer. Tapez-les telles quelles, puis
suivez le lien vers le guide complet.

Dans les exemples, les lignes qui commencent par `#` sont des
commentaires : vous n’avez pas à les taper. Dans Lepton, `help` liste
toutes les commandes et `man COMMAND` affiche la page de manuel d’une
commande (elles sont aussi [sur le site](man.html)). Une visite plus
courte est également disponible dans le système lui-même :
`lepton-tutorial` ([ses leçons](lepton-tutorial.html)).

## 1. Lancer Lepton

Lepton s’exécute dans une machine virtuelle sur votre Mac (il est conçu
pour les puces Apple silicon et les autres machines ARM 64 bits).

1. Téléchargez l’ISO depuis la [page d’accueil](../#download).
2. Dans [UTM](https://mac.getutm.app/), créez une nouvelle machine
   virtuelle : **Virtualize → Linux**, choisissez l’ISO comme image de
   démarrage et donnez-lui au moins 2 Go de mémoire (4 Go pour Firefox).
3. Démarrez-la. Au bout de quelques secondes, une invite de commande
   s’affiche, avec une session ouverte en tant que `root`.

```sh
neofetch            # ce que vous utilisez
uname -a
ls /
```

Il s’agit du système **live** : il fonctionne entièrement en mémoire, si
bien que tout ce que vous faites disparaît à son arrêt. La leçon suivante
le rend permanent.

Pour en savoir plus : [Premiers pas](getting-started.html).

## 2. L’installer sur un disque

1. Arrêtez la machine virtuelle et ajoutez un disque :
   **Drives → New → VirtIO**, d’au moins 4 Go.
2. Démarrez la machine virtuelle et exécutez :

   ```sh
   lepton-install
   ```

   Confirmez le disque, puis créez votre compte : un nom d’utilisateur et
   un mot de passe. (Un disque qui contient d’autres systèmes les
   conserve : Lepton propose alors une partition vide ou l’espace libre.)
3. Lancez `poweroff`, éjectez l’ISO (**CD/DVD → Clear**) et redémarrez la
   machine virtuelle.
4. Connectez-vous avec votre nom d’utilisateur et votre mot de passe.

Le disque comporte désormais deux partitions : `LEPTON-OS`, qui est Lepton
lui-même, et `LEPTON-DATA`, qui contient votre dossier personnel, vos
applications et vos réglages. Une nouvelle version ne remplace que la
première (leçon 17).

Pour en savoir plus : [Installer sur un disque](getting-started.html#install-to-a-disk).

## 3. Le shell

Vous êtes dans `lsh`, le shell de Lepton. Il fonctionne comme zsh ou
bash, avec l’édition de ligne, l’historique, la complétion et une invite
starship.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # des tubes
sleep 30 &                  # une tâche en arrière-plan
jobs
history | tail
```

Appuyez sur **Tab** pour compléter les commandes et les noms de fichiers,
sur **↑** pour l’historique et sur **C-r** pour y faire une recherche
(comme avec fzf : tapez des morceaux d’une commande, Entrée la rappelle).
Vos alias viennent de votre `~/.zshrc`.

Pour en savoir plus : [Le shell](shell.html).

## 4. Les fichiers et l’éditeur

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # l’éditeur
```

`le` est un éditeur dans le style de Spacemacs : vous commencez en mode
normal. Appuyez sur `o` pour ouvrir une ligne en dessous, tapez quelque
chose, appuyez sur **Esc**, puis tapez `:wq` pour enregistrer et quitter
(ou **SPC f s** pour enregistrer). `vi`, `vim` et `emacs` le lancent
aussi.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Pour en savoir plus : [L’éditeur](editor.html).

## 5. L’éditeur, en plus poussé

`le` fait ce que fait Vim, et certaines choses que fait Spacemacs :

- **Macros** : `qa` enregistre, `q` arrête, `@a` rejoue (`100@a`
  s’arrête de lui-même à la dernière ligne). Elles sont conservées : le
  prochain `le` les a aussi.
- **Bloc visuel** : `C-v` sélectionne des colonnes ; `I` ou `A` tape sur
  toutes les lignes à la fois, `d`, `y`, `p` coupent, copient et collent
  des blocs.
- **Registres** : `"ayy` copie dans le registre a, `"ap` le colle.
- **Marques** : `ma` marque l’endroit, `'a` y revient.
- **Remplacer partout** : `:%s/old/new/g` dans le fichier ; `SPC p R`
  dans tout le projet, en demandant à chaque occurrence (`y`, `n`, `!`
  pour toutes) ; `SPC f S` enregistre tous les fichiers modifiés.
- **Souris et collage** : cliquez pour vous déplacer, faites glisser pour
  sélectionner, la molette fait défiler ; Ctrl+Shift+V colle exactement
  ce que vous avez copié.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # puis essayez : gg C-v jj I# Esc
```

Pour en savoir plus : [Éditer avec le](editing.html).

## 6. tmux

`tmux` divise votre écran en fenêtres et en volets, avec votre
`~/.tmux.conf`. Le préfixe est **C-t**.

```sh
tmux
```

Essayez ensuite **C-t c** (une nouvelle fenêtre : un nom vous est
demandé), **C-t n** (la suivante), **C-t v** et **C-t s** (pour diviser
le volet côte à côte, ou en haut et en bas), et **C-t d** pour vous
détacher. `tmux attach` vous y ramène.

Pour en savoir plus : [tmux](tmux.html).

## 7. Le réseau et le Wi-Fi

Le réseau de la machine virtuelle fonctionne tout seul.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # un navigateur web en mode texte
```

Avec un adaptateur Wi-Fi USB transmis à la machine virtuelle (menu
**USB** d’UTM) :

```sh
wifi scan
sudo wifi connect MyNetwork     # demande la phrase de passe
wifi
```

Pour en savoir plus : [Réseau](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub et SSH

```sh
ssh-keygen                      # votre clé, ~/.ssh/id_ed25519
gh auth login                   # un jeton GitHub
gh ssh-key add                  # envoie votre clé
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` vous connecte à vos propres machines avec la même clé.

Pour en savoir plus : [git et GitHub](git.html), [SSH](ssh.html).

## 9. Elixir et les paquets

Les commandes de Lepton sont écrites en Elixir, et vous pouvez écrire les
vôtres.

```sh
iex                                           # Elixir en mode interactif (C-d ou exit pour quitter)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Pour en savoir plus : [Elixir](elixir.html), [Paquets](packages.html).

## 10. Les services

`svc` fait tourner des programmes en arrière-plan et les lance au
démarrage.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c pour arrêter de suivre
sudo svc stop clock
```

Pour en savoir plus : [Services](services.html).

## 11. Les utilisateurs et sudo

Votre compte lance les commandes d’administration avec `sudo`, qui vous
demande votre mot de passe.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # un autre compte, qui peut utiliser sudo
sudo passwd sam
```

Pour en savoir plus : [Utilisateurs et sudo](users.html).

## 12. Périphériques USB, disques et cartes SD

Branchez les périphériques sur le Mac et transmettez-les à la machine
virtuelle depuis le menu **USB** d’UTM. Les hubs, claviers et souris
fonctionnent dès qu’ils apparaissent.

```sh
usb                         # les périphériques USB, sous forme d’arbre de hubs et de ports
input                       # claviers, souris, tablettes
```

Une clé USB ou une carte SD est montée sous `/media` en une seconde ou
deux, et obtient une icône sur le bureau (leçon 19) :

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # puis débranchez-la
```

Pour en savoir plus : [Périphériques USB](usb.html), [Disques et cartes SD](storage.html).

## 13. Plusieurs écrans

Donnez à la machine virtuelle un deuxième écran (dans UTM : ajoutez un
**Display** dont la carte est `virtio-gpu-pci`, et non `virtio-ramfb` ;
voir [écrans](displays.html)). Le bureau s’étend sur les deux. Là, dans
une fenêtre de terminal, `photon display` les liste,
`photon display mirror` affiche la même image sur les deux et
`photon display extend` en refait un seul bureau. **Alt+Shift+Right**
déplace une fenêtre vers l’écran suivant. Si tout paraît trop grand sur
l’un d’eux, `photon display scale 75 2` réduit la taille sur l’écran 2,
et `photon display scale 100 2` la rétablit.

Pour en savoir plus : [Plus d’un écran](displays.html).

## 14. Le son

Donnez à la machine virtuelle un périphérique audio (dans UTM :
**Sound**), puis :

```sh
sound test                  # trois notes
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Sur le bureau, les touches de volume fonctionnent, et le haut-parleur de
la barre des tâches ouvre un réglage du volume.

Pour en savoir plus : [Son](sound.html).

## 15. Bluetooth

Avec un adaptateur Bluetooth USB transmis à la machine virtuelle, mettez
un clavier, une souris ou un casque en mode d’appairage, puis :

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # par nom ou par adresse
bluetooth
```

La première fois, cela installe la prise en charge du Bluetooth
(environ 8 Mo). L’appairage d’un clavier affiche un nombre : tapez-le sur
le clavier Bluetooth et appuyez sur Entrée. Un casque appairé devient la
sortie du son.

Sur le bureau, la rune Bluetooth de la barre des tâches fait la même
chose.

Pour en savoir plus : [Bluetooth](bluetooth.html).

## 16. Vos dotfiles

Lepton lit de vrais fichiers de configuration : votre `~/.zshrc`, votre
`~/.spacemacs`, votre `~/.tmux.conf`, votre invite starship et votre
`~/.gitconfig`.

```sh
keys                        # tous les raccourcis clavier chargés
keys tmux
```

Pour en savoir plus : [Vos dotfiles, appliqués](dotfiles.html).

## 17. Passer à une nouvelle version

Quand une nouvelle version sort :

1. Téléchargez la nouvelle ISO et choisissez-la pour le lecteur
   **CD/DVD** de la machine virtuelle.
2. Démarrez la machine virtuelle, connectez-vous et exécutez
   `sudo lepton-install`. Il trouve votre Lepton et le met à niveau.
3. Lancez `sudo poweroff`, éjectez l’ISO et démarrez la machine
   virtuelle.

Seule `LEPTON-OS` est remplacée : vos fichiers, applications, comptes et
réglages restent en place. Vous pouvez aussi mettre à niveau depuis
Lepton avec une ISO téléchargée : `sudo lepton-install --iso lepton.iso`,
puis `sudo reboot`.

Pour en savoir plus : [Mettre à jour Lepton](updating.html).

## 18. Firefox

Firefox fonctionne sur le bureau. Installez-le dès maintenant (environ
277 Mo), pour qu’il soit prêt quand vous y arriverez :

```sh
sudo app install firefox
```

Pour Firefox, donnez 4 Go de mémoire à la machine virtuelle. Il lit aussi la
vidéo et le son.

Pour en savoir plus : [Firefox](firefox.html), [autres applications](apps.html).

## 19. Le bureau

Dernière étape : le bureau graphique de Lepton, avec une barre des
tâches, des icônes et un menu Start. Une fois sur le bureau :

- Double-cliquez sur **Terminal** sur le bureau, ou appuyez sur
  **Alt+Return**. Toutes les commandes de cette visite fonctionnent dans
  ses fenêtres.
- Double-cliquez sur **Firefox**, ou lancez
  `firefox https://trylepton.app` dans une fenêtre de terminal.
- Déplacez les fenêtres par leur barre de titre ; **Alt+Tab** passe de
  l’une à l’autre.
- **Start** (ou **C-Esc**) contient les applications. La barre des
  tâches affiche le volume, ainsi que le Wi-Fi et le Bluetooth quand le
  matériel est présent, à côté de l’horloge.
- **Print** enregistre une capture d’écran dans `~/Pictures`
  (**Super+Shift+3** sur un clavier Mac), tout comme `screenshot` dans une
  fenêtre de terminal.
- **Exit Desktop** dans le menu Start ramène à la console (tout comme
  **C-Alt-Backspace**) ; là, `sudo poweroff` éteint Lepton.

[Le bureau](desktop.html) contient le guide complet, ainsi que
l’apparence plus sobre, `photon`. Démarrez maintenant le bureau, depuis
la fenêtre de la machine virtuelle (et non depuis une session SSH) :

```sh
classic
```

## Et ensuite

- [Commandes](commands.html) : toutes les commandes et leurs options.
- [Raccourcis clavier](keybindings.html) : ceux de l’éditeur, de tmux et
  du shell.
- [Limitations](limitations.html) : ce que Lepton ne fait pas encore.
