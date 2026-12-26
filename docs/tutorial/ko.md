---
title: 튜토리얼
summary: 첫 부팅부터 셸, 편집기, USB 장치, 사운드, Bluetooth, 업그레이드, Firefox, 그리고 마지막으로 데스크톱까지 Lepton을 차근차근 둘러봅니다.
lang: ko
name: 한국어
toc: 이 페이지의 내용
---

# 튜토리얼

이 투어에서는 Lepton을 내려받는 것부터 시작해 USB 드라이브, 사운드,
Bluetooth, 새 릴리스로 업그레이드하기, Firefox, 그리고 마지막 단계인
데스크톱까지 한 단계씩 살펴봅니다. 레슨마다 직접 실행해 볼 명령이 있습니다.
적힌 그대로 입력한 다음, 링크를 따라가 전체 가이드를 읽어 보세요.

예제에서 `#`으로 시작하는 줄은 주석이므로 입력하지 않습니다. Lepton 안에서
`help`는 모든 명령의 목록을 보여 주고, `man COMMAND`는 그 명령의 매뉴얼
페이지를 보여 줍니다([사이트](man.html)에서도 볼 수 있습니다). OS 안에서 직접
따라 해 볼 수 있는 더 짧은 투어도 있습니다: `lepton-tutorial`
([레슨 목록](lepton-tutorial.html)).

## 1. Lepton 실행하기

Lepton은 Mac의 가상 머신에서 실행됩니다(Apple silicon 및 기타 64비트 ARM
머신용으로 만들어졌습니다).

1. [홈 페이지](../#download)에서 ISO를 내려받습니다.
2. [UTM](https://mac.getutm.app/)에서 새 VM을 만듭니다: **Virtualize →
   Linux**를 선택하고, ISO를 부팅 이미지로 지정한 다음, 메모리를 2 GB 이상
   (Firefox를 쓰려면 4 GB) 할당합니다.
3. VM을 시작합니다. 몇 초 뒤 `root`로 로그인된 프롬프트가 나타납니다.

```sh
neofetch            # 지금 실행 중인 시스템 정보
uname -a
ls /
```

이것은 **라이브** 시스템입니다. 전부 메모리에서 실행되므로, VM을 중지하면
작업한 내용이 모두 사라집니다. 다음 레슨에서 이 시스템을 디스크에 보존합니다.

자세히: [시작하기](getting-started.html).

## 2. 디스크에 설치하기

1. VM을 중지하고 디스크를 추가합니다: **Drives → New → VirtIO**, 4 GB 이상.
2. VM을 시작하고 다음을 실행합니다:

   ```sh
   lepton-install
   ```

   디스크를 확인한 다음, 사용자 이름과 비밀번호를 정해 계정을 만듭니다.
   (다른 시스템이 들어 있는 디스크라면 그 시스템은 그대로 남습니다. Lepton은
   대신 빈 파티션이나 여유 공간을 제안합니다.)
3. `poweroff`를 실행하고, ISO를 꺼낸 다음(**CD/DVD → Clear**) VM을 다시
   시작합니다.
4. 사용자 이름과 비밀번호로 로그인합니다.

이제 디스크에는 파티션이 두 개 있습니다. Lepton 자체가 들어 있는
`LEPTON-OS`와, 홈 디렉터리·앱·설정이 들어 있는 `LEPTON-DATA`입니다. 새
릴리스는 첫 번째 파티션만 교체합니다(레슨 17).

자세히: [디스크에 설치하기](getting-started.html#install-to-a-disk).

## 3. 셸

지금 사용 중인 것은 Lepton의 셸인 `lsh`입니다. zsh나 bash처럼 동작하며, 줄
편집, 히스토리, 자동 완성, starship 프롬프트를 갖추고 있습니다.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # 파이프
sleep 30 &                  # 백그라운드 작업
jobs
history | tail
```

**Tab**을 누르면 명령과 파일 이름이 자동 완성되고, **↑**를 누르면 히스토리를
불러오며, **C-r**로 히스토리를 검색합니다(fzf처럼 명령의 일부를 입력하고
Enter를 누르면 그 명령을 다시 불러옵니다). 별칭(alias)은 `~/.zshrc`에서
가져옵니다.

자세히: [셸](shell.html).

## 4. 파일과 편집기

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # 편집기
```

`le`는 Spacemacs 스타일의 편집기로, 노멀 모드에서 시작합니다. `o`를 눌러
아래에 새 줄을 열고, 무언가를 입력한 다음 **Esc**를 누르고, `:wq`로 저장하고
종료합니다(저장만 하려면 **SPC f s**). `vi`, `vim`, `emacs`로도 실행할 수
있습니다.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

자세히: [편집기](editor.html).

## 5. 편집기 더 알아보기

`le`는 Vim이 하는 일을 모두 하고, Spacemacs의 기능도 몇 가지 지원합니다:

- **매크로**: `qa`로 녹화를 시작하고, `q`로 멈추고, `@a`로 재생합니다
  (`100@a`는 마지막 줄에 이르면 저절로 멈춥니다). 매크로는 저장되므로 다음에
  `le`를 실행해도 남아 있습니다.
- **비주얼 블록**: `C-v`로 열을 선택하고, `I`나 `A`로 모든 줄에 한꺼번에
  입력하며, `d`, `y`, `p`로 블록을 잘라내고, 복사하고, 붙여 넣습니다.
- **레지스터**: `"ayy`는 레지스터 a에 복사하고, `"ap`는 그 내용을 붙여
  넣습니다.
- **마크**: `ma`로 현재 위치를 표시하고, `'a`로 그 위치로 돌아갑니다.
- **전체 바꾸기**: 파일 안에서는 `:%s/old/new/g`를 씁니다. `SPC p R`은
  프로젝트 전체에서 바꾸며, 일치하는 곳마다 물어봅니다(`y`, `n`, 모두
  바꾸려면 `!`). `SPC f S`는 변경된 파일을 모두 저장합니다.
- **마우스와 붙여 넣기**: 클릭하면 커서가 옮겨지고, 드래그하면 선택되며, 휠로
  스크롤합니다. Ctrl+Shift+V는 복사한 내용을 그대로 붙여 넣습니다.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # 그다음 이렇게 해 보세요: gg C-v jj I# Esc
```

자세히: [le에서 편집하기](editing.html).

## 6. tmux

`tmux`는 `~/.tmux.conf` 설정을 사용해 화면을 윈도우와 패인으로 나눕니다.
프리픽스 키는 **C-t**입니다.

```sh
tmux
```

그런 다음 **C-t c**(새 윈도우: 이름을 물어봅니다), **C-t n**(다음 윈도우),
**C-t v**와 **C-t s**(패인을 좌우로, 또는 위아래로 분할), 그리고 세션에서
빠져나오려면(detach) **C-t d**를 눌러 보세요. `tmux attach`로 다시 돌아갈 수
있습니다.

자세히: [tmux](tmux.html).

## 7. 네트워크와 Wi-Fi

VM의 네트워크는 따로 설정하지 않아도 동작합니다.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # 텍스트 웹 브라우저
```

USB Wi-Fi 어댑터를 VM에 연결했다면(UTM의 **USB** 메뉴):

```sh
wifi scan
sudo wifi connect MyNetwork     # 암호를 물어봅니다
wifi
```

자세히: [네트워킹](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub, SSH

```sh
ssh-keygen                      # 내 키, ~/.ssh/id_ed25519
gh auth login                   # GitHub 토큰
gh ssh-key add                  # 내 키 업로드
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server`를 사용하면 같은 키로 내 다른 머신에 로그인할 수 있습니다.

자세히: [git과 GitHub](git.html), [SSH](ssh.html).

## 9. Elixir와 패키지

Lepton의 명령은 Elixir로 작성되어 있으며, 나만의 명령을 직접 작성할 수도
있습니다.

```sh
iex                                           # 대화형 Elixir (나가려면 C-d 또는 exit)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

자세히: [Elixir](elixir.html), [패키지](packages.html).

## 10. 서비스

`svc`는 프로그램을 백그라운드에서 계속 실행하고, 부팅할 때 자동으로
시작합니다.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # 따라가기를 멈추려면 C-c
sudo svc stop clock
```

자세히: [서비스](services.html).

## 11. 사용자와 sudo

내 계정에서 관리자 명령을 실행할 때는 `sudo`를 사용하며, 이때 비밀번호를
묻습니다.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # sudo를 쓸 수 있는 또 다른 계정
sudo passwd sam
```

자세히: [사용자와 sudo](users.html).

## 12. USB 장치, 드라이브, SD 카드

장치를 Mac에 꽂고, UTM의 **USB** 메뉴에서 VM으로 넘겨줍니다. 허브, 키보드,
마우스는 나타나는 즉시 동작합니다.

```sh
usb                         # USB 장치를 허브와 포트의 트리로 표시
input                       # 키보드, 마우스, 태블릿
```

USB 메모리나 SD 카드는 1~2초 안에 `/media` 아래에 마운트되고, 데스크톱에
아이콘이 생깁니다(레슨 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # 그다음 장치를 뽑습니다
```

자세히: [USB 장치](usb.html), [드라이브와 SD 카드](storage.html).

## 13. 디스플레이 추가하기

VM에 두 번째 디스플레이를 추가합니다(UTM: 카드가 `virtio-ramfb`가 아닌
`virtio-gpu-pci`인 **Display**를 추가합니다.
[디스플레이](displays.html) 참고). 데스크톱이 두 디스플레이에 걸쳐
펼쳐집니다. 데스크톱의 터미널 창에서 `photon display`는 디스플레이 목록을
보여 주고, `photon display mirror`는 두 디스플레이에 같은 화면을 표시하며,
`photon display extend`는 다시 하나의 데스크톱으로 이어 줍니다.
**Alt+Shift+Right**는 창을 다음 디스플레이로 옮깁니다. 한 디스플레이에서
화면이 너무 크게 보이면 `photon display scale 75 2`로 디스플레이 2의 화면을
작게 만들고, `photon display scale 100 2`로 원래대로 되돌립니다.

자세히: [여러 디스플레이 사용하기](displays.html).

## 14. 사운드

VM에 사운드 장치를 추가한 다음(UTM: **Sound**):

```sh
sound test                  # 음 세 개
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

데스크톱에서는 볼륨 키가 동작하고, 작업 표시줄의 스피커를 누르면 볼륨 조절
창이 열립니다.

자세히: [사운드](sound.html).

## 15. Bluetooth

USB Bluetooth 어댑터를 VM에 연결한 상태에서 키보드, 마우스 또는 헤드폰을
페어링 모드로 전환한 다음:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # 이름이나 주소로 지정
bluetooth
```

처음 실행할 때 Bluetooth 지원(약 8 MB)이 설치됩니다. 키보드를 페어링하면
숫자가 표시되는데, 그 숫자를 Bluetooth 키보드로 입력하고 Enter를 누르세요.
페어링한 헤드폰으로 소리가 출력됩니다.

데스크톱에서는 작업 표시줄의 Bluetooth 아이콘으로 같은 일을 할 수
있습니다.

자세히: [Bluetooth](bluetooth.html).

## 16. 내 dotfiles

Lepton은 실제 설정 파일을 읽습니다: `~/.zshrc`, `~/.spacemacs`,
`~/.tmux.conf`, starship 프롬프트, `~/.gitconfig`.

```sh
keys                        # 불러온 모든 키 바인딩
keys tmux
```

자세히: [내 dotfiles 적용하기](dotfiles.html).

## 17. 새 릴리스로 업그레이드하기

새 릴리스가 나오면:

1. 새 ISO를 내려받아 VM의 **CD/DVD** 드라이브에 지정합니다.
2. VM을 시작하고 로그인한 다음 `sudo lepton-install`을 실행합니다. 설치된
   Lepton을 찾아 업그레이드합니다.
3. `sudo poweroff`를 실행하고, ISO를 꺼낸 다음 VM을 시작합니다.

교체되는 것은 `LEPTON-OS`뿐이며, 파일, 앱, 계정, 설정은 그대로 남습니다.
내려받은 ISO로 Lepton 안에서 업그레이드할 수도 있습니다:
`sudo lepton-install --iso lepton.iso`를 실행한 다음 `sudo reboot`.

자세히: [Lepton 업데이트하기](updating.html).

## 18. Firefox

Firefox는 데스크톱에서 실행됩니다. 데스크톱에 도착했을 때 바로 쓸 수 있도록
지금 설치해 두세요(약 277 MB):

```sh
sudo app install firefox
```

Firefox를 쓰려면 VM에 메모리를 4 GB 할당하세요. 동영상과 소리도 재생할 수
있습니다.

자세히: [Firefox](firefox.html), [다른 앱](apps.html).

## 19. 데스크톱

마지막 단계는 작업 표시줄, 아이콘, Start 메뉴를 갖춘 Lepton의 그래픽
데스크톱입니다. 데스크톱에 들어가면:

- 데스크톱의 **Terminal**을 더블클릭하거나 **Alt+Return**을 누릅니다. 이
  투어의 모든 명령은 터미널 창에서 동작합니다.
- **Firefox**를 더블클릭하거나, 터미널 창에서 `firefox https://trylepton.app`을
  실행합니다.
- 제목 표시줄을 드래그해 창을 옮기고, **Alt+Tab**으로 창을 전환합니다.
- **Start**(또는 **C-Esc**)에 앱이 있습니다. 작업 표시줄의 시계 옆에는 볼륨이
  있고, 하드웨어가 있으면 Wi-Fi와 Bluetooth도 표시됩니다.
- **Print**는 `~/Pictures`에 스크린샷을 저장합니다(Mac 키보드에서는
  **Super+Shift+3**). 터미널 창에서 `screenshot`을 실행해도 됩니다.
- Start 메뉴의 **Exit Desktop**을 누르면 콘솔로 돌아갑니다
  (**C-Alt-Backspace**도 마찬가지). 콘솔에서 `sudo poweroff`를 실행하면
  Lepton이 꺼집니다.

[데스크톱](desktop.html) 페이지에 전체 가이드와 더 단순한 모양인 `photon`에
대한 설명이 있습니다. 이제 SSH 세션이 아닌 VM 창에서 데스크톱을 시작하세요:

```sh
classic
```

## 다음 단계

- [명령](commands.html): 모든 명령과 옵션.
- [키 바인딩](keybindings.html): 편집기, tmux, 셸의 키 바인딩.
- [제한 사항](limitations.html): Lepton이 아직 하지 못하는 것.
