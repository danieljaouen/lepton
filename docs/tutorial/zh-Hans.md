---
title: 教程
summary: Lepton 的引导式导览：从首次启动开始，依次介绍 shell、编辑器、USB 设备、声音、Bluetooth、升级、Firefox，最后是桌面。
lang: zh-Hans
name: 简体中文
toc: 本页内容
---

# 教程

本导览将带你一步步了解 Lepton：从下载开始，到 USB 驱动器、声音、Bluetooth、升级到新版本、Firefox，最后一步是桌面。每一课都有可以动手尝试的命令。请按原样输入，然后点击链接阅读完整指南。

示例中以 `#` 开头的内容是注释，无需输入。在 Lepton 中，`help` 会列出所有命令，`man COMMAND` 会显示该命令的手册页（[网站上](man.html)也有）。你还可以在系统内体验一个更简短的导览：`lepton-tutorial`（[它的课程](lepton-tutorial.html)）。

## 1. 运行 Lepton

Lepton 运行在 Mac 上的虚拟机中（它专为 Apple 芯片及其他 64 位 ARM 机器构建）。

1. 从[主页](../#download)下载 ISO。
2. 在 [UTM](https://mac.getutm.app/) 中新建一个虚拟机：选择 **Virtualize → Linux**，将 ISO 选为启动映像，并分配 2 GB 或更多内存（使用 Firefox 需要 4 GB）。
3. 启动虚拟机。几秒钟后就会出现提示符，并且已经以 `root` 身份登录。

```sh
neofetch            # 查看你正在运行的系统
uname -a
ls /
```

这是 **Live** 系统：它完全在内存中运行，所以虚拟机一停止，你所做的一切都会消失。下一课会把它保留下来。

更多内容：[入门](getting-started.html)。

## 2. 安装到磁盘

1. 停止虚拟机并添加一块磁盘：**Drives → New → VirtIO**，4 GB 或更大。
2. 启动虚拟机并运行：

   ```sh
   lepton-install
   ```

   确认磁盘，然后创建你的账户：设置用户名和密码。（如果磁盘上已有其他系统，它们会被保留：Lepton 会改用空分区或未分配的空间。）
3. 执行 `poweroff`，弹出 ISO（**CD/DVD → Clear**），然后再次启动虚拟机。
4. 使用你的用户名和密码登录。

现在磁盘上有两个分区：`LEPTON-OS` 是 Lepton 本身，`LEPTON-DATA` 存放你的主目录、应用和设置。新版本只会替换第一个分区（第 17 课）。

更多内容：[安装到磁盘](getting-started.html#install-to-a-disk)。

## 3. Shell

你现在位于 `lsh`，也就是 Lepton 的 shell。它的用法和 zsh 或 bash 一样，支持行编辑、历史记录、补全以及 starship 提示符。

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # 管道
sleep 30 &                  # 后台作业
jobs
history | tail
```

按 **Tab** 补全命令和文件名，按 **↑** 浏览历史记录，按 **C-r** 搜索历史记录（与 fzf 类似：输入命令的一部分，按 Enter 即可调出该命令）。你的别名来自 `~/.zshrc`。

更多内容：[Shell](shell.html)。

## 4. 文件与编辑器

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # 编辑器
```

`le` 是一款 Spacemacs 风格的编辑器：启动后处于普通模式。按 `o` 在下方新开一行，输入一些内容，按 **Esc**，然后输入 `:wq` 保存并退出（或按 **SPC f s** 保存）。`vi`、`vim` 和 `emacs` 也会启动它。

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

更多内容：[编辑器](editor.html)。

## 5. 编辑器进阶

`le` 能做 Vim 能做的事，还能做一些 Spacemacs 的事：

- **宏**：`qa` 开始录制，`q` 停止，`@a` 回放（`100@a` 到达最后一行时会自动停止）。宏会被保存下来：下次打开 `le` 时依然可用。
- **可视块**：`C-v` 按列选择；`I` 或 `A` 可同时在每一行输入，`d`、`y`、`p` 用于剪切和粘贴块。
- **寄存器**：`"ayy` 复制到寄存器 a，`"ap` 将其粘贴。
- **标记**：`ma` 标记当前位置，`'a` 跳回该位置。
- **全局替换**：`:%s/old/new/g` 在当前文件中替换；`SPC p R` 在整个项目中替换，并在每处匹配时询问（`y`、`n`，`!` 表示全部替换）；`SPC f S` 保存所有已修改的文件。
- **鼠标与粘贴**：单击移动光标，拖动进行选择，滚轮用于滚动；Ctrl+Shift+V 会原样粘贴你复制的内容。

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # 然后试试：gg C-v jj I# Esc
```

更多内容：[在 le 中编辑](editing.html)。

## 6. tmux

`tmux` 会读取你的 `~/.tmux.conf`，把屏幕划分为多个窗口和窗格。前缀键是 **C-t**。

```sh
tmux
```

然后试试 **C-t c**（新建窗口：会要求你输入名称）、**C-t n**（切换到下一个窗口）、**C-t v** 和 **C-t s**（左右或上下拆分窗格），以及 **C-t d**（分离会话）。`tmux attach` 可以重新连接回来。

更多内容：[tmux](tmux.html)。

## 7. 网络与 Wi-Fi

虚拟机的网络无需任何设置即可使用。

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # 文本模式的网页浏览器
```

将 USB Wi-Fi 适配器直通给虚拟机后（通过 UTM 的 **USB** 菜单）：

```sh
wifi scan
sudo wifi connect MyNetwork     # 会要求输入密码
wifi
```

更多内容：[网络](networking.html)、[Wi-Fi](wifi.html)。

## 8. git、GitHub 与 SSH

```sh
ssh-keygen                      # 生成你的密钥：~/.ssh/id_ed25519
gh auth login                   # 获取 GitHub 令牌
gh ssh-key add                  # 上传你的密钥
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` 可以用同一把密钥登录你自己的机器。

更多内容：[git 与 GitHub](git.html)、[SSH](ssh.html)。

## 9. Elixir 与软件包

Lepton 的命令是用 Elixir 编写的，你也可以编写自己的命令。

```sh
iex                                           # 交互式 Elixir（按 C-d 或输入 exit 退出）
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

更多内容：[Elixir](elixir.html)、[软件包](packages.html)。

## 10. 服务

`svc` 让程序在后台持续运行，并在开机时自动启动它们。

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # 按 C-c 停止跟踪日志
sudo svc stop clock
```

更多内容：[服务](services.html)。

## 11. 用户与 sudo

你的账户通过 `sudo` 运行管理命令，它会要求你输入密码。

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # 另一个账户，也可以使用 sudo
sudo passwd sam
```

更多内容：[用户与 sudo](users.html)。

## 12. USB 设备、驱动器和 SD 卡

把设备插到 Mac 上，然后通过 UTM 的 **USB** 菜单将其直通给虚拟机。集线器、键盘和鼠标一出现就可以使用。

```sh
usb                         # USB 设备，按集线器和端口以树状显示
input                       # 键盘、鼠标、数位板
```

U 盘或 SD 卡会在一两秒内挂载到 `/media` 下，并在桌面上显示一个图标（第 19 课）：

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # 然后再拔出
```

更多内容：[USB 设备](usb.html)、[驱动器和 SD 卡](storage.html)。

## 13. 更多显示器

给虚拟机添加第二个显示器（在 UTM 中添加一个 **Display**，显卡选择 `virtio-gpu-pci`，而不是 `virtio-ramfb`；参见[显示器](displays.html)）。桌面会横跨两个显示器。在桌面的终端窗口中，`photon display` 会列出所有显示器，`photon display mirror` 让两个显示器显示相同的画面，`photon display extend` 则让它们重新组成一个桌面。**Alt+Shift+Right** 可将窗口移到下一个显示器。如果某个显示器上的内容看起来太大，`photon display scale 75 2` 会把显示器 2 上的内容缩小，`photon display scale 100 2` 则恢复原样。

更多内容：[多个显示器](displays.html)。

## 14. 声音

给虚拟机添加一个声音设备（UTM：**Sound**），然后：

```sh
sound test                  # 播放三个音符
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

在桌面上可以使用音量键，点击任务栏上的扬声器图标会打开音量控制。

更多内容：[声音](sound.html)。

## 15. Bluetooth

将 USB Bluetooth 适配器直通给虚拟机后，让键盘、鼠标或耳机进入配对模式，然后：

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # 按名称或地址
bluetooth
```

第一次使用时，这会安装 Bluetooth 支持（约 8 MB）。配对键盘时会显示一个数字：在这个 Bluetooth 键盘上输入该数字并按 Enter。配对后的耳机会成为声音的播放设备。

在桌面上，任务栏中的 Bluetooth 图标也能完成同样的操作。

更多内容：[Bluetooth](bluetooth.html)。

## 16. 你的 dotfiles

Lepton 会读取真正的配置文件：你的 `~/.zshrc`、`~/.spacemacs`、`~/.tmux.conf`、starship 提示符以及 `~/.gitconfig`。

```sh
keys                        # 已加载的所有按键绑定
keys tmux
```

更多内容：[应用你的 dotfiles](dotfiles.html)。

## 17. 升级到新版本

新版本发布后：

1. 下载新的 ISO，并在虚拟机的 **CD/DVD** 驱动器中选择它。
2. 启动虚拟机，登录，然后运行 `sudo lepton-install`。它会找到你已安装的 Lepton 并进行升级。
3. 执行 `sudo poweroff`，弹出 ISO，然后启动虚拟机。

只有 `LEPTON-OS` 会被替换：你的文件、应用、账户和设置都会保留。你也可以在 Lepton 内部使用下载好的 ISO 进行升级：运行 `sudo lepton-install --iso lepton.iso`，然后运行 `sudo reboot`。

更多内容：[更新 Lepton](updating.html)。

## 18. Firefox

Firefox 在桌面上运行。现在就安装它（约 277 MB），这样到了桌面时就能直接使用：

```sh
sudo app install firefox
```

请为此给虚拟机分配 4 GB 内存。它还能播放视频和声音。

更多内容：[Firefox](firefox.html)、[其他应用](apps.html)。

## 19. 桌面

最后一步：Lepton 的图形桌面，包含任务栏、图标和 Start 菜单。进入桌面后：

- 双击桌面上的 **Terminal**，或按 **Alt+Return**。本导览中的每条命令都可以在它的窗口中运行。
- 双击 **Firefox**，或在终端窗口中运行 `firefox https://trylepton.app`。
- 拖动标题栏来移动窗口；**Alt+Tab** 在窗口之间切换。
- **Start**（或 **C-Esc**）中列出了各个应用。任务栏的时钟旁边有音量控制；如果有相应的硬件，还有 Wi-Fi 和 Bluetooth。
- **Print** 会把截图保存到 `~/Pictures`（Mac 键盘上按 **Super+Shift+3**），在终端窗口中运行 `screenshot` 也可以。
- Start 菜单中的 **Exit Desktop** 会返回控制台（**C-Alt-Backspace** 也可以）；在控制台中运行 `sudo poweroff` 即可关闭 Lepton。

[桌面](desktop.html)页面有完整的指南，还介绍了更简洁的外观 `photon`。现在，请在虚拟机的窗口中（而不是在 SSH 会话中）启动桌面：

```sh
classic
```

## 下一步

- [命令](commands.html)：所有命令及其选项。
- [按键绑定](keybindings.html)：编辑器、tmux 和 shell 的按键绑定。
- [限制](limitations.html)：Lepton 目前还做不到的事情。
