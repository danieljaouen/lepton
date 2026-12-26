---
title: 教學
summary: Lepton 導覽：從第一次開機開始，依序介紹 shell、編輯器、USB 裝置、音效、Bluetooth、升級、Firefox，最後是桌面。
lang: zh-Hant
name: 繁體中文
toc: 本頁內容
---

# 教學

這份導覽會帶你一步步認識 Lepton：從下載開始，到 USB 隨身碟、音效、Bluetooth、升級到新版本、Firefox，最後一步是桌面。每一課都有可以動手試試的指令。請照原樣輸入，然後點選連結閱讀完整的指南。

範例中以 `#` 開頭的內容是註解，不需要輸入。在 Lepton 裡，`help` 會列出所有指令，`man COMMAND` 會顯示該指令的使用手冊（[網站上](man.html)也有）。你也可以在系統內跟著一份更簡短的導覽：`lepton-tutorial`（[它的課程](lepton-tutorial.html)）。

## 1. 執行 Lepton

Lepton 在 Mac 上的虛擬機中執行（它是為 Apple 晶片及其他 64 位元 ARM 機器打造的）。

1. 從[首頁](../#download)下載 ISO。
2. 在 [UTM](https://mac.getutm.app/) 中建立新的虛擬機：選擇 **Virtualize → Linux**，將 ISO 選為開機映像檔，並分配 2 GB 以上的記憶體（使用 Firefox 需要 4 GB）。
3. 啟動虛擬機。幾秒鐘後就會出現提示字元，並且已經以 `root` 身分登入。

```sh
neofetch            # 看看你正在執行的系統
uname -a
ls /
```

這是 **Live** 系統：它完全在記憶體中執行，所以虛擬機一停止，你做的一切都會消失。下一課會把它保留下來。

更多內容：[入門](getting-started.html)。

## 2. 安裝到磁碟

1. 停止虛擬機並新增一顆磁碟：**Drives → New → VirtIO**，4 GB 以上。
2. 啟動虛擬機並執行：

   ```sh
   lepton-install
   ```

   確認磁碟，然後建立你的帳號：設定使用者名稱和密碼。（如果磁碟上已有其他系統，它們會被保留：Lepton 會改用空的分割區或未配置的空間。）
3. 執行 `poweroff`，退出 ISO（**CD/DVD → Clear**），然後再次啟動虛擬機。
4. 使用你的使用者名稱和密碼登入。

現在磁碟上有兩個分割區：`LEPTON-OS` 是 Lepton 本身，`LEPTON-DATA` 存放你的家目錄、應用程式和設定。新版本只會取代第一個分割區（第 17 課）。

更多內容：[安裝到磁碟](getting-started.html#install-to-a-disk)。

## 3. Shell

你現在位於 `lsh`，也就是 Lepton 的 shell。它的用法和 zsh 或 bash 一樣，支援行編輯、歷史紀錄、自動補全以及 starship 提示字元。

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # 管線
sleep 30 &                  # 背景工作
jobs
history | tail
```

按 **Tab** 補全指令和檔案名稱，按 **↑** 瀏覽歷史紀錄，按 **C-r** 搜尋歷史紀錄（和 fzf 一樣：輸入指令的一部分，按 Enter 就能把它叫回來）。你的別名來自 `~/.zshrc`。

更多內容：[Shell](shell.html)。

## 4. 檔案與編輯器

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # 編輯器
```

`le` 是一款 Spacemacs 風格的編輯器：啟動後處於一般模式。按 `o` 在下方開新的一行，輸入一些內容，按 **Esc**，然後輸入 `:wq` 儲存並離開（或按 **SPC f s** 儲存）。`vi`、`vim` 和 `emacs` 也會啟動它。

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

更多內容：[編輯器](editor.html)。

## 5. 編輯器進階

`le` 能做 Vim 能做的事，也能做一些 Spacemacs 的事：

- **巨集**：`qa` 開始錄製，`q` 停止，`@a` 播放（`100@a` 到達最後一行時會自動停止）。巨集會被儲存下來：下次開啟 `le` 時依然可以使用。
- **視覺區塊**：`C-v` 依欄選取；`I` 或 `A` 可同時在每一行輸入，`d`、`y`、`p` 用來剪下和貼上區塊。
- **暫存器**：`"ayy` 複製到暫存器 a，`"ap` 將它貼上。
- **標記**：`ma` 標記目前位置，`'a` 跳回該位置。
- **全面取代**：`:%s/old/new/g` 在目前的檔案中取代；`SPC p R` 在整個專案中取代，並在每個符合處詢問（`y`、`n`，`!` 表示全部取代）；`SPC f S` 儲存所有已修改的檔案。
- **滑鼠與貼上**：按一下移動游標，拖曳來選取，滾輪用來捲動；Ctrl+Shift+V 會原封不動地貼上你複製的內容。

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # 然後試試：gg C-v jj I# Esc
```

更多內容：[在 le 中編輯](editing.html)。

## 6. tmux

`tmux` 會讀取你的 `~/.tmux.conf`，把螢幕分割成多個視窗和窗格。前置鍵是 **C-t**。

```sh
tmux
```

接著試試 **C-t c**（開新視窗：會要求你輸入名稱）、**C-t n**（切換到下一個視窗）、**C-t v** 和 **C-t s**（左右或上下分割窗格），以及 **C-t d**（中斷連結）。`tmux attach` 可以重新連回來。

更多內容：[tmux](tmux.html)。

## 7. 網路與 Wi-Fi

虛擬機的網路不需要任何設定就能使用。

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # 文字模式的網頁瀏覽器
```

將 USB Wi-Fi 網卡傳遞給虛擬機後（透過 UTM 的 **USB** 選單）：

```sh
wifi scan
sudo wifi connect MyNetwork     # 會要求輸入密碼
wifi
```

更多內容：[網路](networking.html)、[Wi-Fi](wifi.html)。

## 8. git、GitHub 與 SSH

```sh
ssh-keygen                      # 產生你的金鑰：~/.ssh/id_ed25519
gh auth login                   # 取得 GitHub 權杖
gh ssh-key add                  # 上傳你的金鑰
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` 可以用同一把金鑰登入你自己的機器。

更多內容：[git 與 GitHub](git.html)、[SSH](ssh.html)。

## 9. Elixir 與套件

Lepton 的指令是用 Elixir 撰寫的，你也可以撰寫自己的指令。

```sh
iex                                           # 互動式 Elixir（按 C-d 或輸入 exit 離開）
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

更多內容：[Elixir](elixir.html)、[套件](packages.html)。

## 10. 服務

`svc` 讓程式在背景持續執行，並在開機時自動啟動。

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # 按 C-c 停止追蹤日誌
sudo svc stop clock
```

更多內容：[服務](services.html)。

## 11. 使用者與 sudo

你的帳號透過 `sudo` 執行管理指令，它會要求你輸入密碼。

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # 另一個帳號，也可以使用 sudo
sudo passwd sam
```

更多內容：[使用者與 sudo](users.html)。

## 12. USB 裝置、磁碟機和 SD 卡

把裝置插到 Mac 上，再透過 UTM 的 **USB** 選單傳遞給虛擬機。集線器、鍵盤和滑鼠一出現就能使用。

```sh
usb                         # USB 裝置，依集線器和連接埠以樹狀顯示
input                       # 鍵盤、滑鼠、繪圖板
```

USB 隨身碟或 SD 卡會在一兩秒內掛載到 `/media` 底下，並在桌面上顯示一個圖示（第 19 課）：

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # 然後再拔除
```

更多內容：[USB 裝置](usb.html)、[磁碟機和 SD 卡](storage.html)。

## 13. 更多顯示器

為虛擬機加上第二台顯示器（在 UTM 中新增一個 **Display**，顯示卡選擇 `virtio-gpu-pci`，而不是 `virtio-ramfb`；請參閱[顯示器](displays.html)）。桌面會橫跨兩台顯示器。在桌面的終端機視窗中，`photon display` 會列出所有顯示器，`photon display mirror` 讓兩台顯示器顯示相同的畫面，`photon display extend` 則讓它們重新組成一個桌面。**Alt+Shift+Right** 會把視窗移到下一台顯示器。如果某台顯示器上的內容看起來太大，`photon display scale 75 2` 會把顯示器 2 上的內容縮小，`photon display scale 100 2` 則會恢復原狀。

更多內容：[多台顯示器](displays.html)。

## 14. 音效

為虛擬機加上音效裝置（UTM：**Sound**），然後：

```sh
sound test                  # 播放三個音符
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

在桌面上可以使用音量鍵，點選工作列上的喇叭圖示會開啟音量控制。

更多內容：[音效](sound.html)。

## 15. Bluetooth

將 USB Bluetooth 傳輸器傳遞給虛擬機後，讓鍵盤、滑鼠或耳機進入配對模式，然後：

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # 依名稱或位址
bluetooth
```

第一次使用時，這會安裝 Bluetooth 支援（約 8 MB）。配對鍵盤時會顯示一組數字：在這個 Bluetooth 鍵盤上輸入該數字並按 Enter。配對好的耳機會成為播放聲音的裝置。

在桌面上，工作列中的 Bluetooth 圖示也能完成同樣的操作。

更多內容：[Bluetooth](bluetooth.html)。

## 16. 你的 dotfiles

Lepton 會讀取真正的設定檔：你的 `~/.zshrc`、`~/.spacemacs`、`~/.tmux.conf`、starship 提示字元以及 `~/.gitconfig`。

```sh
keys                        # 已載入的所有按鍵綁定
keys tmux
```

更多內容：[套用你的 dotfiles](dotfiles.html)。

## 17. 升級到新版本

新版本推出後：

1. 下載新的 ISO，並在虛擬機的 **CD/DVD** 光碟機中選擇它。
2. 啟動虛擬機，登入，然後執行 `sudo lepton-install`。它會找到你已安裝的 Lepton 並進行升級。
3. 執行 `sudo poweroff`，退出 ISO，然後啟動虛擬機。

只有 `LEPTON-OS` 會被取代：你的檔案、應用程式、帳號和設定都會保留。你也可以在 Lepton 內使用下載好的 ISO 升級：執行 `sudo lepton-install --iso lepton.iso`，然後執行 `sudo reboot`。

更多內容：[更新 Lepton](updating.html)。

## 18. Firefox

Firefox 在桌面上執行。現在就安裝它（約 277 MB），等你到了桌面就能直接使用：

```sh
sudo app install firefox
```

請為此給虛擬機分配 4 GB 記憶體。它也能播放影片和聲音。

更多內容：[Firefox](firefox.html)、[其他應用程式](apps.html)。

## 19. 桌面

最後一步：Lepton 的圖形化桌面，包含工作列、圖示和 Start 選單。進入桌面後：

- 在桌面上按兩下 **Terminal**，或按 **Alt+Return**。這份導覽中的每個指令都能在它的視窗中執行。
- 按兩下 **Firefox**，或在終端機視窗中執行 `firefox https://trylepton.app`。
- 拖曳標題列來移動視窗；**Alt+Tab** 可在視窗之間切換。
- **Start**（或 **C-Esc**）裡有各個應用程式。工作列的時鐘旁邊有音量控制；如果有相應的硬體，還有 Wi-Fi 和 Bluetooth。
- **Print** 會把螢幕截圖儲存到 `~/Pictures`（Mac 鍵盤上按 **Super+Shift+3**），在終端機視窗中執行 `screenshot` 也可以。
- Start 選單中的 **Exit Desktop** 會回到主控台（**C-Alt-Backspace** 也可以）；在主控台執行 `sudo poweroff` 即可關閉 Lepton。

[桌面](desktop.html)頁面有完整的指南，也介紹了更簡潔的外觀 `photon`。現在，請在虛擬機的視窗中（而不是在 SSH 工作階段中）啟動桌面：

```sh
classic
```

## 下一步

- [指令](commands.html)：所有指令及其選項。
- [按鍵綁定](keybindings.html)：編輯器、tmux 和 shell 的按鍵綁定。
- [限制](limitations.html)：Lepton 目前還做不到的事。
