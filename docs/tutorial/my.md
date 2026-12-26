---
title: သင်ခန်းစာ
summary: ပထမဆုံး boot လုပ်ခြင်းမှ shell၊ editor၊ USB စက်ပစ္စည်းများ၊ အသံ၊ Bluetooth၊ upgrade လုပ်ခြင်း၊ Firefox နှင့် နောက်ဆုံးတွင် desktop အထိ Lepton ကို တစ်ဆင့်ချင်း လမ်းညွှန်ပြသပေးသည့် ခရီးစဉ်။
lang: my
name: မြန်မာ
toc: ဤစာမျက်နှာတွင်
---

# သင်ခန်းစာ

ဤခရီးစဉ်သည် Lepton ကို ဒေါင်းလုဒ်လုပ်ခြင်းမှစ၍ USB drive များ၊ အသံ၊ Bluetooth၊ release အသစ်သို့ upgrade လုပ်ခြင်း၊ Firefox နှင့် နောက်ဆုံးအဆင့်အဖြစ် desktop အထိ တစ်ဆင့်ချင်း လမ်းပြပေးပါသည်။ သင်ခန်းစာတိုင်းတွင် စမ်းကြည့်ရန် command များ ပါဝင်ပါသည်။ ၎င်းတို့ကို ရေးထားသည့်အတိုင်း ရိုက်ထည့်ပြီး လမ်းညွှန်အပြည့်အစုံအတွက် link ကို နှိပ်ပါ။

ဥပမာများထဲတွင် `#` ဖြင့် စသော စာကြောင်းများသည် comment များ ဖြစ်ပါသည်: ၎င်းတို့ကို ရိုက်ထည့်ရန် မလိုပါ။ Lepton ထဲတွင် `help` သည် command အားလုံးကို စာရင်းပြပေးပြီး `man COMMAND` သည် ထို command ၏ manual page ကို ပြပေးပါသည် (၎င်းတို့ကို [ဝဘ်ဆိုက်ပေါ်တွင်](man.html) လည်း ကြည့်နိုင်ပါသည်)။ OS ထဲတွင်ပင် လုပ်ဆောင်နိုင်သည့် ပိုတိုသော ခရီးစဉ်တစ်ခုလည်း ရှိပါသည်: `lepton-tutorial` ([၎င်း၏ သင်ခန်းစာများ](lepton-tutorial.html))။

## 1. Lepton ကို run ခြင်း

Lepton သည် သင့် Mac ပေါ်ရှိ virtual machine ထဲတွင် run ပါသည် (၎င်းကို Apple silicon နှင့် အခြား 64-bit ARM စက်များအတွက် တည်ဆောက်ထားပါသည်)။

1. [ပင်မစာမျက်နှာ](../#download) မှ ISO ကို ဒေါင်းလုဒ်လုပ်ပါ။
2. [UTM](https://mac.getutm.app/) တွင် VM အသစ်တစ်ခု ဖန်တီးပါ: **Virtualize → Linux** ကို ရွေးပါ၊ ISO ကို boot image အဖြစ် ရွေးချယ်ပြီး memory 2 GB သို့မဟုတ် ထို့ထက်ပို (Firefox အတွက် 4 GB) ပေးပါ။
3. ၎င်းကို စတင်ပါ။ စက္ကန့်အနည်းငယ်အကြာတွင် `root` အဖြစ် login ဝင်ပြီးသား prompt ကို တွေ့ရပါမည်။

```sh
neofetch            # သင် run နေသည့်စနစ်
uname -a
ls /
```

ဤသည်မှာ **ယာယီစနစ်** (live system) ဖြစ်ပါသည်: ၎င်းသည် memory ထဲတွင်သာ လုံးဝ run သောကြောင့် ၎င်းရပ်သွားသည့်အခါ သင်လုပ်ထားသမျှ ပျောက်သွားပါမည်။ နောက်သင်ခန်းစာတွင် ၎င်းကို သိမ်းထားပါမည်။

ထပ်မံသိရှိရန်: [စတင်အသုံးပြုခြင်း](getting-started.html)။

## 2. disk ပေါ်တွင် install လုပ်ခြင်း

1. VM ကို ရပ်ပြီး disk တစ်ခု ထည့်ပါ: **Drives → New → VirtIO**၊ 4 GB သို့မဟုတ် ထို့ထက်ပို။
2. VM ကို စတင်ပြီး အောက်ပါကို run ပါ:

   ```sh
   lepton-install
   ```

   disk ကို အတည်ပြုပြီးနောက် သင့်အကောင့်ကို ဖန်တီးပါ: user name နှင့် password။ (အခြားစနစ်များ ရှိပြီးသား disk တွင် ၎င်းတို့ကို ဆက်ထားပေးပါသည်: Lepton က partition အလွတ် သို့မဟုတ် နေရာလွတ်ကို အစားထိုး ရွေးချယ်ခွင့်ပေးပါသည်။)
3. `poweroff` လုပ်ပါ၊ ISO ကို ထုတ်ပါ (**CD/DVD → Clear**)၊ ထို့နောက် VM ကို ပြန်စတင်ပါ။
4. သင့် user name နှင့် password ဖြင့် login ဝင်ပါ။

ယခု disk တွင် partition နှစ်ခု ရှိပါသည်: Lepton ကိုယ်တိုင်ဖြစ်သော `LEPTON-OS` နှင့် သင့် home၊ app များနှင့် setting များကို သိမ်းထားသော `LEPTON-DATA`။ release အသစ်သည် ပထမ partition ကိုသာ အစားထိုးပါသည် (သင်ခန်းစာ 17)။

ထပ်မံသိရှိရန်: [disk ပေါ်တွင် install လုပ်ခြင်း](getting-started.html#install-to-a-disk)။

## 3. Shell

သင်သည် Lepton ၏ shell ဖြစ်သော `lsh` ထဲတွင် ရှိနေပါသည်။ ၎င်းသည် zsh သို့မဟုတ် bash ကဲ့သို့ အလုပ်လုပ်ပြီး စာကြောင်းပြင်ဆင်ခြင်း၊ history၊ completion နှင့် starship prompt တို့ ပါဝင်ပါသည်။

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # pipe များ
sleep 30 &                  # background job တစ်ခု
jobs
history | tail
```

command နှင့် file အမည်များကို ဖြည့်ရန် **Tab** ကို၊ history အတွက် **↑** ကို၊ history ထဲတွင် ရှာရန် **C-r** ကို နှိပ်ပါ (fzf ကဲ့သို့: command ၏ အစိတ်အပိုင်းအချို့ကို ရိုက်ပါ၊ Enter က ၎င်းကို ပြန်ခေါ်ပေးပါသည်)။ သင့် alias များသည် သင့် `~/.zshrc` မှ လာပါသည်။

ထပ်မံသိရှိရန်: [Shell](shell.html)။

## 4. File များနှင့် editor

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # editor
```

`le` သည် Spacemacs ပုံစံ editor တစ်ခု ဖြစ်ပါသည်: သင်သည် normal mode တွင် စတင်ပါသည်။ အောက်တွင် စာကြောင်းအသစ်ဖွင့်ရန် `o` ကို နှိပ်ပါ၊ တစ်ခုခု ရိုက်ပါ၊ **Esc** ကို နှိပ်ပါ၊ ထို့နောက် save လုပ်ပြီး ထွက်ရန် `:wq` ကို ရိုက်ပါ (သို့မဟုတ် save လုပ်ရန် **SPC f s**)။ `vi`၊ `vim` နှင့် `emacs` တို့ကလည်း ၎င်းကို ဖွင့်ပေးပါသည်။

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

ထပ်မံသိရှိရန်: [Editor](editor.html)။

## 5. editor ၏ နောက်ထပ်လုပ်ဆောင်ချက်များ

`le` သည် Vim လုပ်နိုင်သည်များကို လုပ်နိုင်ပြီး Spacemacs ၏ လုပ်ဆောင်ချက်အချို့ကိုလည်း လုပ်နိုင်ပါသည်:

- **Macro များ**: `qa` က record စလုပ်သည်၊ `q` က ရပ်သည်၊ `@a` က ပြန်ဖွင့်သည် (`100@a` သည် နောက်ဆုံးစာကြောင်းတွင် အလိုအလျောက် ရပ်ပါသည်)။ ၎င်းတို့ကို သိမ်းထားသောကြောင့် နောက်တစ်ကြိမ် `le` တွင်လည်း ရှိနေပါမည်။
- **ကော်လံလိုက် ရွေးချယ်ခြင်း (Visual block)**: `C-v` က ကော်လံများကို ရွေးသည်; `I` သို့မဟုတ် `A` က စာကြောင်းတိုင်းတွင် တစ်ပြိုင်နက် ရိုက်ထည့်ပေးပြီး `d`၊ `y`၊ `p` တို့က block များကို cut နှင့် paste လုပ်ပေးပါသည်။
- **Register များ**: `"ayy` က register a ထဲသို့ copy ကူးပြီး `"ap` က ၎င်းကို paste လုပ်ပါသည်။
- **Mark များ**: `ma` က နေရာကို မှတ်ထားပြီး `'a` က ထိုနေရာသို့ ပြန်သွားပါသည်။
- **နေရာတိုင်းတွင် အစားထိုးခြင်း**: file ထဲတွင် `:%s/old/new/g`; project တစ်ခုလုံးတွင် `SPC p R` ကို သုံးပြီး တွေ့သည့်နေရာတိုင်းတွင် မေးပါသည် (`y`၊ `n`၊ အားလုံးအတွက် `!`); `SPC f S` က ပြောင်းထားသော file အားလုံးကို save လုပ်ပါသည်။
- **Mouse နှင့် paste**: ရွှေ့ရန် click နှိပ်ပါ၊ ရွေးရန် drag ဆွဲပါ၊ wheel ဖြင့် scroll လုပ်ပါ; Ctrl+Shift+V က သင် copy ကူးထားသည့်အတိုင်း အတိအကျ paste လုပ်ပေးပါသည်။

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # ထို့နောက် စမ်းကြည့်ပါ: gg C-v jj I# Esc
```

ထပ်မံသိရှိရန်: [le ဖြင့် ပြင်ဆင်ခြင်း](editing.html)။

## 6. tmux

`tmux` သည် သင့် `~/.tmux.conf` ကို အသုံးပြု၍ သင့်မျက်နှာပြင်ကို window နှင့် pane များအဖြစ် ခွဲပေးပါသည်။ prefix မှာ **C-t** ဖြစ်ပါသည်။

```sh
tmux
```

ထို့နောက် **C-t c** (window အသစ်: အမည်ကို မေးပါမည်)၊ **C-t n** (နောက် window)၊ **C-t v** နှင့် **C-t s** (pane ကို ဘယ်ညာ သို့မဟုတ် အပေါ်အောက် ခွဲရန်) နှင့် detach လုပ်ရန် **C-t d** တို့ကို စမ်းကြည့်ပါ။ `tmux attach` က ၎င်းကို ပြန်ခေါ်ပေးပါသည်။

ထပ်မံသိရှိရန်: [tmux](tmux.html)။

## 7. Network နှင့် Wi-Fi

VM ၏ network သည် အလိုအလျောက် အလုပ်လုပ်ပါသည်။

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # စာသားသုံး web browser
```

VM သို့ ပေးထားသော USB Wi-Fi adapter တစ်ခုဖြင့် (UTM ၏ **USB** menu):

```sh
wifi scan
sudo wifi connect MyNetwork     # Wi-Fi password ကို မေးပါမည်
wifi
```

ထပ်မံသိရှိရန်: [Network ချိတ်ဆက်ခြင်း](networking.html)၊ [Wi-Fi](wifi.html)။

## 8. git၊ GitHub နှင့် SSH

```sh
ssh-keygen                      # သင့် key၊ ~/.ssh/id_ed25519
gh auth login                   # GitHub token တစ်ခု
gh ssh-key add                  # သင့် key ကို upload လုပ်ရန်
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` သည် တူညီသော key ဖြင့် သင့်ကိုယ်ပိုင်စက်များသို့ login ဝင်ပေးပါသည်။

ထပ်မံသိရှိရန်: [git နှင့် GitHub](git.html)၊ [SSH](ssh.html)။

## 9. Elixir နှင့် package များ

Lepton ၏ command များကို Elixir ဖြင့် ရေးထားပြီး သင်ကိုယ်တိုင်လည်း command များ ရေးနိုင်ပါသည်။

```sh
iex                                           # interactive Elixir (ထွက်ရန် C-d သို့မဟုတ် exit)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

ထပ်မံသိရှိရန်: [Elixir](elixir.html)၊ [Package များ](packages.html)။

## 10. Service များ

`svc` သည် program များကို background တွင် ဆက်လက် run နေစေပြီး boot တက်ချိန်တွင် ၎င်းတို့ကို စတင်ပေးပါသည်။

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # ဆက်ကြည့်နေခြင်းကို ရပ်ရန် C-c
sudo svc stop clock
```

ထပ်မံသိရှိရန်: [Service များ](services.html)။

## 11. User များနှင့် sudo

သင့်အကောင့်သည် စီမံခန့်ခွဲရေး command များကို `sudo` ဖြင့် run ပြီး ၎င်းက သင့် password ကို မေးပါသည်။

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # sudo သုံးနိုင်သော နောက်ထပ်အကောင့်တစ်ခု
sudo passwd sam
```

ထပ်မံသိရှိရန်: [User များနှင့် sudo](users.html)။

## 12. USB စက်ပစ္စည်းများ၊ drive များနှင့် SD card များ

စက်ပစ္စည်းများကို Mac တွင် တပ်ပြီး UTM ၏ **USB** menu မှ VM သို့ ပေးပါ။ Hub၊ keyboard နှင့် mouse တို့သည် ပေါ်လာသည်နှင့် ချက်ချင်း အလုပ်လုပ်ပါသည်။

```sh
usb                         # USB စက်ပစ္စည်းများ၊ hub နှင့် port များ၏ tree ပုံစံဖြင့်
input                       # keyboard၊ mouse၊ tablet များ
```

USB stick သို့မဟုတ် SD card တစ်ခုကို တစ်စက္ကန့်နှစ်စက္ကန့်အတွင်း `/media` အောက်တွင် mount လုပ်ပေးပြီး desktop ပေါ်တွင် icon တစ်ခု ပေါ်လာပါမည် (သင်ခန်းစာ 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # ထို့နောက် ၎င်းကို ဖြုတ်ပါ
```

ထပ်မံသိရှိရန်: [USB စက်ပစ္စည်းများ](usb.html)၊ [Drive များနှင့် SD card များ](storage.html)။

## 13. နောက်ထပ် display များ

VM ကို ဒုတိယ display တစ်ခု ပေးပါ (UTM: card သည် `virtio-gpu-pci` ဖြစ်ပြီး `virtio-ramfb` မဟုတ်သော **Display** တစ်ခု ထည့်ပါ; [display များ](displays.html) ကို ကြည့်ပါ)။ desktop သည် display နှစ်ခုလုံးပေါ်တွင် ဖြန့်ကျက်သွားပါမည်။ ထိုနေရာတွင် terminal window တစ်ခုထဲ၌ `photon display` က display များကို စာရင်းပြပေးပြီး `photon display mirror` က နှစ်ခုလုံးတွင် တူညီသောပုံကို ပြပေးကာ `photon display extend` က ၎င်းတို့ကို desktop တစ်ခုတည်းအဖြစ် ပြန်ပြောင်းပေးပါသည်။ **Alt+Shift+Right** က window ကို နောက် display သို့ ရွှေ့ပေးပါသည်။ display တစ်ခုပေါ်တွင် အရာများ အလွန်ကြီးနေပါက `photon display scale 75 2` က display 2 တွင် ၎င်းတို့ကို သေးငယ်စေပြီး `photon display scale 100 2` က မူလအတိုင်း ပြန်ထားပေးပါသည်။

ထပ်မံသိရှိရန်: [display တစ်ခုထက်ပို၍ အသုံးပြုခြင်း](displays.html)။

## 14. အသံ

VM ကို အသံ device တစ်ခု ပေးပါ (UTM: **Sound**)၊ ထို့နောက်:

```sh
sound test                  # အသံ note သုံးခု
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

desktop ပေါ်တွင် volume key များ အလုပ်လုပ်ပြီး taskbar ရှိ speaker က volume control ကို ဖွင့်ပေးပါသည်။

ထပ်မံသိရှိရန်: [အသံ](sound.html)။

## 15. Bluetooth

VM သို့ ပေးထားသော USB Bluetooth adapter တစ်ခုဖြင့် keyboard၊ mouse သို့မဟုတ် headphone ကို pairing mode သို့ ထားပြီးနောက်:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # အမည် သို့မဟုတ် address ဖြင့်
bluetooth
```

ပထမအကြိမ်တွင် ၎င်းက Bluetooth support ကို install လုပ်ပါသည် (8 MB ခန့်)။ keyboard ကို pair လုပ်သည့်အခါ နံပါတ်တစ်ခု ပြပါမည်: ၎င်းကို Bluetooth keyboard ပေါ်တွင် ရိုက်ပြီး Enter နှိပ်ပါ။ pair လုပ်ထားသော headphone များမှ အသံ ထွက်လာပါမည်။

desktop ပေါ်တွင် taskbar ရှိ Bluetooth သင်္ကေတကလည်း ထိုအရာများကို လုပ်ဆောင်ပေးပါသည်။

ထပ်မံသိရှိရန်: [Bluetooth](bluetooth.html)။

## 16. သင့် dotfile များ

Lepton သည် တကယ့် configuration file များကို ဖတ်ပါသည်: သင့် `~/.zshrc`၊ `~/.spacemacs`၊ `~/.tmux.conf`၊ starship prompt နှင့် `~/.gitconfig`။

```sh
keys                        # load လုပ်ထားသော key binding အားလုံး
keys tmux
```

ထပ်မံသိရှိရန်: [သင့် dotfile များကို အသုံးချခြင်း](dotfiles.html)။

## 17. release အသစ်သို့ upgrade လုပ်ခြင်း

release အသစ် ထွက်လာသည့်အခါ:

1. ISO အသစ်ကို ဒေါင်းလုဒ်လုပ်ပြီး VM ၏ **CD/DVD** drive အတွက် ၎င်းကို ရွေးပါ။
2. VM ကို စတင်ပါ၊ login ဝင်ပါ၊ ထို့နောက် `sudo lepton-install` ကို run ပါ။ ၎င်းက သင့် Lepton ကို ရှာပြီး upgrade လုပ်ပေးပါသည်။
3. `sudo poweroff` လုပ်ပါ၊ ISO ကို ထုတ်ပြီး VM ကို စတင်ပါ။

`LEPTON-OS` ကိုသာ အစားထိုးပါသည်: သင့် file များ၊ app များ၊ အကောင့်များနှင့် setting များ ဆက်ရှိနေပါမည်။ ဒေါင်းလုဒ်လုပ်ထားသော ISO ဖြင့် Lepton ထဲမှလည်း upgrade လုပ်နိုင်ပါသည်: `sudo lepton-install --iso lepton.iso`၊ ထို့နောက် `sudo reboot`။

ထပ်မံသိရှိရန်: [Lepton ကို update လုပ်ခြင်း](updating.html)။

## 18. Firefox

Firefox သည် desktop ပေါ်တွင် run ပါသည်။ ထိုနေရာသို့ ရောက်သည့်အခါ အသင့်ဖြစ်နေစေရန် ယခုပင် install လုပ်ထားပါ (277 MB ခန့်):

```sh
sudo app install firefox
```

၎င်းအတွက် VM ကို memory 4 GB ပေးပါ။ ၎င်းသည် video နှင့် အသံကိုလည်း ဖွင့်နိုင်ပါသည်။

ထပ်မံသိရှိရန်: [Firefox](firefox.html)၊ [အခြား app များ](apps.html)။

## 19. Desktop

နောက်ဆုံးအဆင့်: taskbar၊ icon များနှင့် Start menu ပါဝင်သော Lepton ၏ graphical desktop။ ထိုနေရာသို့ ရောက်သည်နှင့်:

- desktop ပေါ်ရှိ **Terminal** ကို double-click နှိပ်ပါ၊ သို့မဟုတ် **Alt+Return** ကို နှိပ်ပါ။ ဤခရီးစဉ်ရှိ command တိုင်းသည် ၎င်း၏ window များထဲတွင် အလုပ်လုပ်ပါသည်။
- **Firefox** ကို double-click နှိပ်ပါ၊ သို့မဟုတ် terminal window တစ်ခုထဲတွင် `firefox https://trylepton.app` ကို run ပါ။
- window များကို ၎င်းတို့၏ title bar မှ ဆွဲရွှေ့ပါ; **Alt+Tab** ဖြင့် ၎င်းတို့ကြား ပြောင်းနိုင်ပါသည်။
- **Start** (သို့မဟုတ် **C-Esc**) တွင် app များ ရှိပါသည်။ taskbar တွင် နာရီဘေး၌ volume နှင့် hardware ရှိပါက Wi-Fi နှင့် Bluetooth တို့ ရှိပါသည်။
- **Print** က screenshot ကို `~/Pictures` ထဲ သိမ်းပေးပြီး (Mac keyboard ပေါ်တွင် **Super+Shift+3**)၊ terminal window ထဲရှိ `screenshot` ကလည်း ထိုနည်းတူ လုပ်ပေးပါသည်။
- Start menu ရှိ **Exit Desktop** က console သို့ ပြန်သွားပါသည် (**C-Alt-Backspace** ကလည်း ထိုနည်းတူ); ထိုနေရာတွင် `sudo poweroff` က Lepton ကို ပိတ်ပေးပါသည်။

[Desktop](desktop.html) တွင် လမ်းညွှန်အပြည့်အစုံနှင့် ပိုရိုးရှင်းသော ပုံစံဖြစ်သည့် `photon` ကို ဖော်ပြထားပါသည်။ ယခု VM ၏ window မှ desktop ကို စတင်ပါ (SSH session မှ မဟုတ်ပါ):

```sh
classic
```

## ဆက်လက်လေ့လာရန်

- [Command များ](commands.html): command တိုင်းနှင့် ၎င်း၏ option များ။
- [Key binding များ](keybindings.html): editor၊ tmux နှင့် shell တို့၏ key binding များ။
- [ကန့်သတ်ချက်များ](limitations.html): Lepton မလုပ်နိုင်သေးသည့်အရာများ။
