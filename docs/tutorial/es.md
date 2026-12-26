---
title: Tutorial
summary: Un recorrido guiado por Lepton, desde el primer arranque hasta el shell, el editor, los dispositivos USB, el sonido, Bluetooth, las actualizaciones, Firefox y, por último, el escritorio.
lang: es
name: Español
toc: En esta página
---

# Tutorial

Este recorrido te lleva por Lepton paso a paso, desde la descarga hasta
las unidades USB, el sonido, Bluetooth, la actualización a una nueva
versión, Firefox y, como último paso, el escritorio. Cada lección tiene
comandos para probar. Escríbelos tal cual y después sigue el enlace a la
guía completa.

Las líneas que empiezan por `#` en los ejemplos son comentarios: no hace
falta escribirlas. Dentro de Lepton, `help` muestra todos los comandos y
`man COMMAND` muestra su página de manual (también están
[en el sitio](man.html)). Hay además un recorrido más corto que puedes
hacer dentro del propio sistema: `lepton-tutorial`
([sus lecciones](lepton-tutorial.html)).

## 1. Ejecuta Lepton

Lepton se ejecuta en una máquina virtual en tu Mac (está hecho para Apple
silicon y otras máquinas ARM de 64 bits).

1. Descarga la ISO desde la [página de inicio](../#download).
2. En [UTM](https://mac.getutm.app/), crea una nueva máquina virtual:
   **Virtualize → Linux**, elige la ISO como imagen de arranque y asígnale
   2 GB de memoria o más (4 GB para Firefox).
3. Iníciala. En unos segundos verás un prompt, con la sesión iniciada como
   `root`.

```sh
neofetch            # qué estás ejecutando
uname -a
ls /
```

Este es el sistema **en vivo**: se ejecuta por completo en memoria, así
que todo lo que hagas se pierde al apagarlo. La siguiente lección lo
conserva.

Más: [Primeros pasos](getting-started.html).

## 2. Instálalo en un disco

1. Detén la máquina virtual y añade un disco: **Drives → New → VirtIO**,
   de 4 GB o más.
2. Inicia la máquina virtual y ejecuta:

   ```sh
   lepton-install
   ```

   Confirma el disco y luego crea tu cuenta: un nombre de usuario y una
   contraseña. (Un disco con otros sistemas los conserva: Lepton te ofrece
   en su lugar una partición vacía o el espacio libre).
3. Ejecuta `poweroff`, expulsa la ISO (**CD/DVD → Clear**) y vuelve a
   iniciar la máquina virtual.
4. Inicia sesión con tu nombre de usuario y tu contraseña.

El disco tiene ahora dos particiones: `LEPTON-OS`, que es el propio
Lepton, y `LEPTON-DATA`, que guarda tu carpeta personal, tus aplicaciones
y tus ajustes. Una nueva versión solo reemplaza la primera (lección 17).

Más: [Instalar en un disco](getting-started.html#install-to-a-disk).

## 3. El shell

Estás en `lsh`, el shell de Lepton. Funciona como zsh o bash, con edición
de línea, historial, autocompletado y un prompt de starship.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # tuberías
sleep 30 &                  # un trabajo en segundo plano
jobs
history | tail
```

Pulsa **Tab** para completar comandos y nombres de archivo, **↑** para el
historial y **C-r** para buscar en él (como en fzf: escribe partes de un
comando y Enter lo recupera). Tus alias vienen de tu `~/.zshrc`.

Más: [El shell](shell.html).

## 4. Archivos y el editor

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # el editor
```

`le` es un editor al estilo de Spacemacs: empiezas en modo normal. Pulsa
`o` para abrir una línea debajo, escribe algo, pulsa **Esc** y luego `:wq`
para guardar y salir (o **SPC f s** para guardar). `vi`, `vim` y `emacs`
también lo abren.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Más: [El editor](editor.html).

## 5. Más sobre el editor

`le` hace lo que hace Vim, y algunas cosas de Spacemacs:

- **Macros**: `qa` graba, `q` detiene la grabación, `@a` la reproduce
  (`100@a` se detiene solo en la última línea). Se guardan: el próximo
  `le` también las tiene.
- **Bloque visual**: `C-v` selecciona columnas; `I` o `A` escriben en
  todas las líneas a la vez, y `d`, `y`, `p` cortan, copian y pegan
  bloques.
- **Registros**: `"ayy` copia en el registro a, `"ap` lo pega.
- **Marcas**: `ma` marca el lugar, `'a` vuelve a él.
- **Reemplazar en todas partes**: `:%s/old/new/g` en el archivo;
  `SPC p R` en todo el proyecto, preguntando en cada coincidencia (`y`,
  `n`, `!` para todas); `SPC f S` guarda todos los archivos modificados.
- **Ratón y pegado**: haz clic para moverte, arrastra para seleccionar,
  la rueda desplaza; Ctrl+Shift+V pega exactamente lo que copiaste.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # luego prueba: gg C-v jj I# Esc
```

Más: [Edición en le](editing.html).

## 6. tmux

`tmux` divide tu pantalla en ventanas y paneles, con tu `~/.tmux.conf`.
El prefijo es **C-t**.

```sh
tmux
```

Luego prueba **C-t c** (una ventana nueva: te pide un nombre), **C-t n**
(la siguiente), **C-t v** y **C-t s** (dividen el panel uno al lado del
otro, o arriba y abajo) y **C-t d** para desconectarte. `tmux attach` lo
recupera.

Más: [tmux](tmux.html).

## 7. La red y el Wi-Fi

La red de la máquina virtual funciona sola.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # un navegador web en modo texto
```

Con un adaptador Wi-Fi USB conectado a la máquina virtual (menú **USB**
de UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # pide la contraseña
wifi
```

Más: [Redes](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub y SSH

```sh
ssh-keygen                      # tu clave, ~/.ssh/id_ed25519
gh auth login                   # un token de GitHub
gh ssh-key add                  # sube tu clave
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` inicia sesión en tus propias máquinas con la misma clave.

Más: [git y GitHub](git.html), [SSH](ssh.html).

## 9. Elixir y paquetes

Los comandos de Lepton están escritos en Elixir, y puedes escribir los
tuyos.

```sh
iex                                           # Elixir interactivo (C-d o exit para salir)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Más: [Elixir](elixir.html), [Paquetes](packages.html).

## 10. Servicios

`svc` mantiene programas en ejecución en segundo plano y los inicia al
arrancar.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c para dejar de seguirlo
sudo svc stop clock
```

Más: [Servicios](services.html).

## 11. Usuarios y sudo

Tu cuenta ejecuta comandos de administración con `sudo`, que te pide tu
contraseña.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # otra cuenta, que puede usar sudo
sudo passwd sam
```

Más: [Usuarios y sudo](users.html).

## 12. Dispositivos USB, unidades y tarjetas SD

Conecta los dispositivos al Mac y pásalos a la máquina virtual desde el
menú **USB** de UTM. Los hubs, teclados y ratones funcionan en cuanto
aparecen.

```sh
usb                         # los dispositivos USB, como un árbol de hubs y puertos
input                       # teclados, ratones, tabletas
```

Una memoria USB o una tarjeta SD se monta en `/media` en uno o dos
segundos y aparece con un icono en el escritorio (lección 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # luego desconéctala
```

Más: [Dispositivos USB](usb.html), [Unidades y tarjetas SD](storage.html).

## 13. Más pantallas

Dale a la máquina virtual una segunda pantalla (en UTM: añade un
**Display** cuya tarjeta sea `virtio-gpu-pci`, no `virtio-ramfb`; consulta
[pantallas](displays.html)). El escritorio se extiende por ambas. Allí,
en una ventana de terminal, `photon display` las muestra,
`photon display mirror` muestra la misma imagen en las dos y
`photon display extend` vuelve a convertirlas en un solo escritorio.
**Alt+Shift+Right** mueve una ventana a la siguiente pantalla. Si en una
de ellas todo se ve demasiado grande, `photon display scale 75 2` lo
reduce en la pantalla 2, y `photon display scale 100 2` lo devuelve a su
tamaño.

Más: [Más de una pantalla](displays.html).

## 14. Sonido

Dale a la máquina virtual un dispositivo de sonido (en UTM: **Sound**) y
luego:

```sh
sound test                  # tres notas
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

En el escritorio funcionan las teclas de volumen, y el altavoz de la
barra de tareas abre un control de volumen.

Más: [Sonido](sound.html).

## 15. Bluetooth

Con un adaptador Bluetooth USB conectado a la máquina virtual, pon un
teclado, un ratón o unos auriculares en modo de emparejamiento y luego:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # por nombre o por dirección
bluetooth
```

La primera vez, esto instala la compatibilidad con Bluetooth (unos 8 MB).
Al emparejar un teclado aparece un número: escríbelo en el teclado
Bluetooth y pulsa Enter. Los auriculares emparejados pasan a ser la
salida del sonido.

En el escritorio, la runa de Bluetooth de la barra de tareas hace lo
mismo.

Más: [Bluetooth](bluetooth.html).

## 16. Tus dotfiles

Lepton lee archivos de configuración reales: tu `~/.zshrc`, tu
`~/.spacemacs`, tu `~/.tmux.conf`, tu prompt de starship y tu
`~/.gitconfig`.

```sh
keys                        # todos los atajos de teclado que se cargaron
keys tmux
```

Más: [Tus dotfiles, aplicados](dotfiles.html).

## 17. Actualiza a una nueva versión

Cuando salga una nueva versión:

1. Descarga la nueva ISO y elígela para la unidad **CD/DVD** de la
   máquina virtual.
2. Inicia la máquina virtual, inicia sesión y ejecuta
   `sudo lepton-install`. Encuentra tu Lepton y lo actualiza.
3. Ejecuta `sudo poweroff`, expulsa la ISO e inicia la máquina virtual.

Solo se reemplaza `LEPTON-OS`: tus archivos, aplicaciones, cuentas y
ajustes se conservan. También puedes actualizar desde dentro de Lepton
con una ISO descargada: `sudo lepton-install --iso lepton.iso` y después
`sudo reboot`.

Más: [Actualizar Lepton](updating.html).

## 18. Firefox

Firefox se ejecuta en el escritorio. Instálalo ahora (unos 277 MB), para
que esté listo cuando llegues allí:

```sh
sudo app install firefox
```

Asigna 4 GB de memoria a la máquina virtual para usarlo. También
reproduce vídeo y sonido.

Más: [Firefox](firefox.html), [otras aplicaciones](apps.html).

## 19. El escritorio

El último paso: el escritorio gráfico de Lepton, con barra de tareas,
iconos y menú Start. Una vez allí:

- Haz doble clic en **Terminal** en el escritorio, o pulsa
  **Alt+Return**. Todos los comandos de este recorrido funcionan en sus
  ventanas.
- Haz doble clic en **Firefox**, o ejecuta `firefox https://trylepton.app`
  en una ventana de terminal.
- Arrastra las ventanas por su barra de título; **Alt+Tab** cambia entre
  ellas.
- **Start** (o **C-Esc**) contiene las aplicaciones. La barra de tareas
  tiene el volumen, y el Wi-Fi y el Bluetooth cuando hay hardware para
  ellos, junto al reloj.
- **Print** guarda una captura de pantalla en `~/Pictures`
  (**Super+Shift+3** en un teclado de Mac), y `screenshot` hace lo mismo
  en una ventana de terminal.
- **Exit Desktop** en el menú Start vuelve a la consola (igual que
  **C-Alt-Backspace**); allí, `sudo poweroff` apaga Lepton.

[El escritorio](desktop.html) tiene la guía completa, y el aspecto más
sencillo, `photon`. Ahora inicia el escritorio desde la ventana de la
máquina virtual (no desde una sesión SSH):

```sh
classic
```

## Siguientes pasos

- [Comandos](commands.html): todos los comandos y sus opciones.
- [Atajos de teclado](keybindings.html): los del editor, los de tmux y los
  del shell.
- [Limitaciones](limitations.html): lo que Lepton aún no hace.
