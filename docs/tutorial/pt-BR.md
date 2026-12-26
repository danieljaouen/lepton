---
title: Tutorial
summary: Um tour guiado pelo Lepton, da primeira inicialização ao shell, ao editor, aos dispositivos USB, ao som, ao Bluetooth, às atualizações, ao Firefox e, por último, à área de trabalho.
lang: pt-BR
name: Português (Brasil)
toc: Nesta página
---

# Tutorial

Este tour apresenta o Lepton passo a passo: do download aos pendrives,
ao som, ao Bluetooth, à atualização para uma nova versão, ao Firefox e,
como último passo, à área de trabalho. Cada lição tem comandos para você
experimentar. Digite-os exatamente como estão e depois siga o link para
o guia completo.

Nos exemplos, as linhas que começam com `#` são comentários: você não
precisa digitá-las. Dentro do Lepton, `help` lista todos os comandos e
`man COMMAND` mostra a página de manual de um comando (elas também estão
[no site](man.html)). Há também um tour mais curto que você pode fazer
dentro do próprio sistema: `lepton-tutorial`
([as lições dele](lepton-tutorial.html)).

## 1. Execute o Lepton

O Lepton roda em uma máquina virtual no seu Mac (ele foi feito para
Apple Silicon e outras máquinas ARM de 64 bits).

1. Baixe o ISO na [página inicial](../#download).
2. No [UTM](https://mac.getutm.app/), crie uma nova VM:
   **Virtualize → Linux**, escolha o ISO como imagem de boot e dê a ela
   2 GB de memória ou mais (4 GB para o Firefox).
3. Inicie a VM. Depois de alguns segundos, você verá um prompt, já
   conectado como `root`.

```sh
neofetch            # o que você está executando
uname -a
ls /
```

Este é o sistema **live**: ele roda inteiramente na memória, então tudo
o que você fizer se perde quando ele é desligado. A próxima lição o
mantém.

Mais: [Primeiros passos](getting-started.html).

## 2. Instale em um disco

1. Desligue a VM e adicione um disco: **Drives → New → VirtIO**, com
   4 GB ou mais.
2. Inicie a VM e execute:

   ```sh
   lepton-install
   ```

   Confirme o disco e depois crie sua conta: um nome de usuário e uma
   senha. (Se o disco tiver outros sistemas, eles são preservados: o
   Lepton oferece uma partição vazia ou espaço livre.)
3. Execute `poweroff`, ejete o ISO (**CD/DVD → Clear**) e inicie a VM
   novamente.
4. Entre com seu nome de usuário e sua senha.

Agora o disco tem duas partições: `LEPTON-OS`, que é o próprio Lepton,
e `LEPTON-DATA`, que guarda sua pasta pessoal, seus apps e suas
configurações. Uma nova versão substitui só a primeira (lição 17).

Mais: [Instalar em um disco](getting-started.html#install-to-a-disk).

## 3. O shell

Você está no `lsh`, o shell do Lepton. Ele funciona como o zsh ou o
bash, com edição de linha, histórico, autocompletar e um prompt
starship.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # pipes
sleep 30 &                  # um job em segundo plano
jobs
history | tail
```

Pressione **Tab** para completar comandos e nomes de arquivos, **↑**
para o histórico e **C-r** para pesquisar nele (como no fzf: digite
partes de um comando e Enter o traz de volta). Seus aliases vêm do seu
`~/.zshrc`.

Mais: [O shell](shell.html).

## 4. Arquivos e o editor

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # o editor
```

O `le` é um editor no estilo do Spacemacs: você começa no modo normal.
Pressione `o` para abrir uma linha abaixo, digite algo, pressione
**Esc** e depois `:wq` para salvar e sair (ou **SPC f s** para salvar).
`vi`, `vim` e `emacs` também o abrem.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Mais: [O editor](editor.html).

## 5. Mais sobre o editor

O `le` faz o que o Vim faz, e algumas coisas que o Spacemacs faz:

- **Macros**: `qa` grava, `q` para, `@a` reproduz (`100@a` para sozinho
  na última linha). Elas ficam salvas: o próximo `le` também as tem.
- **Visual block**: `C-v` seleciona colunas; `I` ou `A` digitam em
  todas as linhas de uma vez, e `d`, `y`, `p` recortam e colam blocos.
- **Registradores**: `"ayy` copia para o registrador a, `"ap` cola o
  conteúdo dele.
- **Marcas**: `ma` marca o lugar, `'a` volta para ele.
- **Substituir em todo lugar**: `:%s/old/new/g` no arquivo; `SPC p R` no
  projeto inteiro, perguntando a cada ocorrência (`y`, `n`, `!` para
  todas); `SPC f S` salva todos os arquivos alterados.
- **Mouse e colar**: clique para mover, arraste para selecionar, a roda
  do mouse rola a tela; Ctrl+Shift+V cola exatamente o que você copiou.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # depois experimente: gg C-v jj I# Esc
```

Mais: [Editando no le](editing.html).

## 6. tmux

O `tmux` divide sua tela em janelas e painéis, usando o seu
`~/.tmux.conf`. O prefixo é **C-t**.

```sh
tmux
```

Depois experimente **C-t c** (uma nova janela: ele pede um nome),
**C-t n** (a próxima), **C-t v** e **C-t s** (dividem o painel lado a
lado, ou em cima e embaixo) e **C-t d** para desanexar. `tmux attach` a
traz de volta.

Mais: [tmux](tmux.html).

## 7. A rede e o Wi-Fi

A rede da VM funciona sozinha.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # um navegador web em modo texto
```

Com um adaptador Wi-Fi USB repassado para a VM (menu **USB** do UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # pede a senha da rede
wifi
```

Mais: [Rede](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub e SSH

```sh
ssh-keygen                      # sua chave, ~/.ssh/id_ed25519
gh auth login                   # um token do GitHub
gh ssh-key add                  # envia sua chave
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` entra nas suas próprias máquinas com a mesma chave.

Mais: [git e GitHub](git.html), [SSH](ssh.html).

## 9. Elixir e pacotes

Os comandos do Lepton são escritos em Elixir, e você pode escrever os
seus.

```sh
iex                                           # Elixir, interativo (C-d ou exit para sair)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Mais: [Elixir](elixir.html), [Pacotes](packages.html).

## 10. Serviços

O `svc` mantém programas rodando em segundo plano e os inicia no boot.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c para parar de acompanhar
sudo svc stop clock
```

Mais: [Serviços](services.html).

## 11. Usuários e sudo

Sua conta executa comandos administrativos com `sudo`, que pede a sua
senha.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # outra conta, que pode usar sudo
sudo passwd sam
```

Mais: [Usuários e sudo](users.html).

## 12. Dispositivos USB, unidades e cartões SD

Conecte os dispositivos ao Mac e repasse-os para a VM pelo menu **USB**
do UTM. Hubs, teclados e mouses funcionam assim que aparecem.

```sh
usb                         # os dispositivos USB, como uma árvore de hubs e portas
input                       # teclados, mouses, mesas digitalizadoras
```

Um pendrive ou cartão SD é montado em `/media` em um ou dois segundos e
ganha um ícone na área de trabalho (lição 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # depois desconecte
```

Mais: [Dispositivos USB](usb.html), [Unidades e cartões SD](storage.html).

## 13. Mais telas

Dê à VM uma segunda tela (UTM: adicione um **Display** cuja placa seja
`virtio-gpu-pci`, e não `virtio-ramfb`; veja
[telas](displays.html)). A área de trabalho se estende pelas duas. Lá,
em uma janela de terminal, `photon display` lista as telas,
`photon display mirror` mostra a mesma imagem nas duas e
`photon display extend` as transforma novamente em uma só área de
trabalho. **Alt+Shift+Right** move uma janela para a próxima tela. Se
tudo parecer grande demais em uma delas, `photon display scale 75 2`
diminui o tamanho na tela 2, e `photon display scale 100 2` volta ao
normal.

Mais: [Mais de uma tela](displays.html).

## 14. Som

Dê à VM um dispositivo de som (UTM: **Sound**) e depois:

```sh
sound test                  # três notas
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Na área de trabalho, as teclas de volume funcionam, e o alto-falante da
barra de tarefas abre um controle de volume.

Mais: [Som](sound.html).

## 15. Bluetooth

Com um adaptador Bluetooth USB repassado para a VM, coloque um teclado,
um mouse ou um fone de ouvido em modo de pareamento e depois:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # pelo nome ou pelo endereço
bluetooth
```

Na primeira vez, isso instala o suporte a Bluetooth (cerca de 8 MB).
Ao parear um teclado, aparece um número: digite-o no teclado Bluetooth e
pressione Enter. Fones de ouvido pareados passam a ser a saída de som.

Na área de trabalho, a runa do Bluetooth na barra de tarefas faz as
mesmas coisas.

Mais: [Bluetooth](bluetooth.html).

## 16. Seus dotfiles

O Lepton lê arquivos de configuração de verdade: seu `~/.zshrc`,
`~/.spacemacs`, `~/.tmux.conf`, o prompt starship e o `~/.gitconfig`.

```sh
keys                        # todos os atalhos de teclado carregados
keys tmux
```

Mais: [Seus dotfiles, aplicados](dotfiles.html).

## 17. Atualize para uma nova versão

Quando sair uma nova versão:

1. Baixe o novo ISO e escolha-o para a unidade **CD/DVD** da VM.
2. Inicie a VM, entre e execute `sudo lepton-install`. Ele encontra o
   seu Lepton e o atualiza.
3. Execute `sudo poweroff`, ejete o ISO e inicie a VM.

Só a `LEPTON-OS` é substituída: seus arquivos, apps, contas e
configurações continuam lá. Você também pode atualizar de dentro do
Lepton com um ISO baixado: `sudo lepton-install --iso lepton.iso` e
depois `sudo reboot`.

Mais: [Atualizando o Lepton](updating.html).

## 18. Firefox

O Firefox roda na área de trabalho. Instale-o agora (cerca de 277 MB),
para que ele esteja pronto quando você chegar lá:

```sh
sudo app install firefox
```

Dê à VM 4 GB de memória para ele. Ele também reproduz vídeo e som.

Mais: [Firefox](firefox.html), [outros apps](apps.html).

## 19. A área de trabalho

O último passo: a área de trabalho gráfica do Lepton, com barra de
tarefas, ícones e um menu Iniciar. Quando chegar lá:

- Clique duas vezes em **Terminal** na área de trabalho ou pressione
  **Alt+Return**. Todos os comandos deste tour funcionam nas janelas
  dele.
- Clique duas vezes em **Firefox** ou execute
  `firefox https://trylepton.app` em uma janela de terminal.
- Arraste as janelas pela barra de título; **Alt+Tab** alterna entre
  elas.
- **Start** (ou **C-Esc**) tem os apps. A barra de tarefas mostra, ao
  lado do relógio, o volume e também o Wi-Fi e o Bluetooth quando há
  hardware para eles.
- **Print** salva uma captura de tela em `~/Pictures`
  (**Super+Shift+3** em um teclado de Mac), assim como `screenshot` em
  uma janela de terminal.
- **Exit Desktop** no menu Iniciar volta para o console (assim como
  **C-Alt-Backspace**); lá, `sudo poweroff` desliga o Lepton.

[A área de trabalho](desktop.html) tem o guia completo e o visual mais
simples, `photon`. Agora inicie a área de trabalho, na janela da VM
(não em uma sessão SSH):

```sh
classic
```

## Próximos passos

- [Comandos](commands.html): todos os comandos e suas opções.
- [Atalhos de teclado](keybindings.html): os do editor, do tmux e do
  shell.
- [Limitações](limitations.html): o que o Lepton ainda não faz.
