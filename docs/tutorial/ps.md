---
title: د زده کړې لارښود
summary: د Lepton یوه لارښوونکې کتنه، له لومړي بوټ څخه نیولې تر شیل، اېډیټر، USB وسایلو، غږ، Bluetooth، لوړونو، Firefox او په پای کې ډیسکټاپ پورې.
lang: ps
name: پښتو
toc: په دې پاڼه کې
---

# د زده کړې لارښود

دا کتنه تاسو ګام په ګام د Lepton له لارې بیايي: له ډاونلوډ څخه نیولې تر USB
ډرایوونو، غږ، Bluetooth، نوې خپرونې ته لوړولو، Firefox او د وروستي ګام په
توګه ډیسکټاپ پورې. په هر لوست کې د ازمېښت لپاره کمانډونه شته. هغه همداسې
ولیکئ، بیا د بشپړ لارښود لینک تعقیب کړئ.

په بېلګو کې هغه کرښې چې په `#` پیلېږي تبصرې دي: هغه مه لیکئ. د Lepton
دننه، `help` ټول کمانډونه ښيي او `man COMMAND` د هر کمانډ د لارښود پاڼه
ښيي (دا پاڼې [په وېبپاڼه](man.html) هم شته). یوه لنډه کتنه هم شته چې د
عامل سیسټم دننه یې ترسره کولی شئ: `lepton-tutorial`
([د هغې لوستونه](lepton-tutorial.html)).

## 1. د Lepton چلول

Lepton ستاسو په Mac کې په یوه مجازي ماشین کې چلېږي (دا د Apple silicon او
نورو 64-bit ARM ماشینونو لپاره جوړ شوی).

1. ISO له [کورپاڼې](../#download) ډاونلوډ کړئ.
2. په [UTM](https://mac.getutm.app/) کې یو نوی مجازي ماشین جوړ کړئ: **Virtualize →
   Linux**، ISO د بوټ انځور په توګه وټاکئ، او 2 GB یا ډېره حافظه ورکړئ
   (د Firefox لپاره 4 GB).
3. هغه پیل کړئ. له څو ثانیو وروسته د کمانډ پرامپټ ښکاري، او تاسو د `root` په توګه ننوتي یاست.

```sh
neofetch            # څه شی چلېږي
uname -a
ls /
```

دا **ژوندی** سیسټم دی: بشپړ په حافظه کې چلېږي، نو هر څه چې پکې کوئ، د
ودرېدو سره له منځه ځي. راتلونکی لوست یې ساتي.

نور: [پیل کول](getting-started.html).

## 2. په ډیسک نصبول

1. مجازي ماشین ودروئ او یو ډیسک ورزیات کړئ: **Drives → New → VirtIO**، 4 GB یا ډېر.
2. مجازي ماشین پیل کړئ او دا وچلوئ:

   ```sh
   lepton-install
   ```

   ډیسک تایید کړئ، بیا خپل حساب جوړ کړئ: کارن نوم او پټنوم. (هغه ډیسک چې نور
   سیسټمونه پرې وي، هغه ساتي: Lepton پر ځای یې یوه تشه پارټیشن یا خالي ځای
   وړاندې کوي.)
3. `poweroff`، ISO وباسئ (**CD/DVD → Clear**) او مجازي ماشین بیا پیل کړئ.
4. په خپل کارن نوم او پټنوم ننوځئ.

اوس ډیسک دوه پارټیشنونه لري: `LEPTON-OS`، چې پخپله Lepton دی، او
`LEPTON-DATA`، چې ستاسو کور فولډر، اپلیکیشنونه او تنظیمات ساتي. نوې خپرونه
یوازې لومړی پارټیشن بدلوي (لوست 17).

نور: [په ډیسک نصبول](getting-started.html#install-to-a-disk).

## 3. شیل

تاسو اوس په `lsh` کې یاست، د Lepton شیل. دا د zsh یا bash په څېر کار کوي، د
کرښې سمون، تاریخچې، بشپړونې او starship پرامپټ سره.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # پایپونه
sleep 30 &                  # د شالید دنده
jobs
history | tail
```

د کمانډونو او فایل نومونو د بشپړولو لپاره **Tab** کېکاږئ، د تاریخچې لپاره
**↑**، او په هغې کې د لټون لپاره **C-r** (د fzf په څېر: د کمانډ برخې ولیکئ،
Enter یې بېرته راوړي). ستاسو alias ګانې له `~/.zshrc` څخه راځي.

نور: [شیل](shell.html).

## 4. فایلونه او اېډیټر

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # اېډیټر
```

`le` د Spacemacs په سبک یو اېډیټر دی: په normal حالت کې پیلېږي. د اوسنۍ
کرښې لاندې د نوې کرښې د پرانیستلو لپاره `o` کېکاږئ، یو څه ولیکئ، **Esc**
کېکاږئ، بیا د خوندي کولو او وتلو لپاره `:wq` (یا یوازې د خوندي کولو لپاره
**SPC f s**). `vi`، `vim` او `emacs` هم همدا اېډیټر پیلوي.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

نور: [اېډیټر](editor.html).

## 5. د اېډیټر نور امکانات

`le` هغه څه کوي چې Vim یې کوي، او ځینې هغه څه چې Spacemacs یې کوي:

- **ماکروګانې**: `qa` ثبت پیلوي، `q` یې دروي، `@a` یې چلوي (`100@a` پخپله په
  وروستۍ کرښه درېږي). دا خوندي کېږي: راتلونکی `le` یې هم لري.
- **عمودي ټاکنه**: `C-v` ستنې ټاکي؛ `I` یا `A` په یو وخت په هره کرښه لیکي، او
  `d`، `y`، `p` بلاکونه پرې کوي، کاپي کوي او پېسټ کوي.
- **راجسترونه**: `"ayy` په a راجستر کې کاپي کوي، `"ap` یې پېسټ کوي.
- **نښې**: `ma` ځای په نښه کوي، `'a` بېرته هغه ته ځي.
- **په هر ځای کې بدلون**: `:%s/old/new/g` په فایل کې؛ `SPC p R` په ټوله پروژه
  کې، او په هر مطابقت کې پوښتنه کوي (`y`، `n`، `!` د ټولو لپاره)؛ `SPC f S` هر
  بدل شوی فایل خوندي کوي.
- **موږک او پېسټ**: کلیک کرسر خوځوي، کشول متن ټاکي، او څرخ سکرول کوي؛
  Ctrl+Shift+V دقیقاً هغه څه پېسټ کوي چې تاسو کاپي کړي.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # بیا دا وازمویئ: gg C-v jj I# Esc
```

نور: [په le کې سمون](editing.html).

## 6. tmux

`tmux` ستاسو سکرین په کړکیو او برخو (panes) وېشي، ستاسو د `~/.tmux.conf` له
مخې. مختاړی (prefix) **C-t** دی.

```sh
tmux
```

بیا **C-t c** وازمویئ (نوې کړکۍ: نوم یې غواړي)، **C-t n** (بله کړکۍ)،
**C-t v** او **C-t s** (برخه څنګ په څنګ، یا پورته او ښکته وېشي)، او د جلا
کېدو (detach) لپاره **C-t d**. `tmux attach` یې بېرته راوړي.

نور: [tmux](tmux.html).

## 7. شبکه او Wi-Fi

د مجازي ماشین شبکه پخپله کار کوي.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # متني وېب براوزر
```

کله چې یو USB Wi-Fi اډاپټر مجازي ماشین ته ورکړل شوی وي (د UTM **USB** مېنو):

```sh
wifi scan
sudo wifi connect MyNetwork     # د شبکې پټنوم غواړي
wifi
```

نور: [شبکه](networking.html)، [Wi-Fi](wifi.html).

## 8. git، GitHub او SSH

```sh
ssh-keygen                      # ستاسو کیلي، ~/.ssh/id_ed25519
gh auth login                   # د GitHub ټوکن
gh ssh-key add                  # د خپلې کیلي اپلوډ
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` په همدې کیلي ستاسو خپلو ماشینونو ته ننوځي.

نور: [git او GitHub](git.html)، [SSH](ssh.html).

## 9. Elixir او پکېجونه

د Lepton کمانډونه په Elixir لیکل شوي، او تاسو هم کولی شئ خپل کمانډونه ولیکئ.

```sh
iex                                           # Elixir، تعاملي (د وتلو لپاره C-d یا exit)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

نور: [Elixir](elixir.html)، [پکېجونه](packages.html).

## 10. خدمتونه

`svc` پروګرامونه په شالید کې چالان ساتي او د بوټ پر وخت یې پیلوي.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # د تعقیب د درولو لپاره C-c
sudo svc stop clock
```

نور: [خدمتونه](services.html).

## 11. کارنان او sudo

ستاسو حساب اداري کمانډونه د `sudo` په مرسته چلوي، چې ستاسو پټنوم غواړي.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # بل حساب، چې sudo کارولی شي
sudo passwd sam
```

نور: [کارنان او sudo](users.html).

## 12. USB وسایل، ډرایوونه او SD کارتونه

وسایل Mac ته ونښلوئ او د UTM له **USB** مېنو یې مجازي ماشین ته ورکړئ.
هبونه، کیبورډونه او موږکان همدا چې ښکاره شي، کار کوي.

```sh
usb                         # USB وسایل، د هبونو او پورټونو د ونې په بڼه
input                       # کیبورډونه، موږکان، ټابلېټونه
```

USB سټیک یا SD کارت په یوې یا دوو ثانیو کې د `/media` لاندې ماونټ کېږي، او
په ډیسکټاپ کې یو آیکن ترلاسه کوي (لوست 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # بیا یې وباسئ
```

نور: [USB وسایل](usb.html)، [ډرایوونه او SD کارتونه](storage.html).

## 13. نور سکرینونه

مجازي ماشین ته دویم سکرین ورکړئ (په UTM کې: یو **Display** ورزیات کړئ چې
کارت یې `virtio-gpu-pci` وي، نه `virtio-ramfb`؛ [سکرینونه](displays.html)
وګورئ). ډیسکټاپ په دواړو خپرېږي. هلته، د ټرمینل په یوه کړکۍ کې،
`photon display` سکرینونه لېست کوي، `photon display mirror` په دواړو یو شان
انځور ښيي، او `photon display extend` یې بیا یو ډیسکټاپ کوي.
**Alt+Shift+Right** کړکۍ بل سکرین ته لېږدوي. که په یوه سکرین شیان ډېر لوی
ښکاري، `photon display scale 75 2` یې په 2 سکرین کې کوچني کوي، او
`photon display scale 100 2` یې بېرته پخواني حالت ته راګرځوي.

نور: [له یوه څخه ډېر سکرینونه](displays.html).

## 14. غږ

مجازي ماشین ته د غږ وسیله ورکړئ (په UTM کې: **Sound**)، بیا:

```sh
sound test                  # درې نغمې
volume                      # پایله، د بېلګې په توګه: Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

په ډیسکټاپ کې، د غږ تڼۍ کار کوي، او د ټاسک بار سپیکر د غږ کنټرول پرانیزي.

نور: [غږ](sound.html).

## 15. Bluetooth

کله چې یو USB Bluetooth اډاپټر مجازي ماشین ته ورکړل شوی وي، یو کیبورډ،
موږک یا هېډفون د جوړېدو (pairing) حالت ته واچوئ، بیا:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # د نوم یا پتې له مخې
bluetooth
```

په لومړي ځل، دا کمانډ د Bluetooth ملاتړ نصبوي (شاوخوا 8 MB). د کیبورډ
جوړول یوه شمېره ښيي: هغه د Bluetooth په کیبورډ ولیکئ او Enter کېکاږئ. جوړ
شوي هېډفونونه هغه ځای کېږي چې غږ پکې غږېږي.

په ډیسکټاپ کې، په ټاسک بار کې د Bluetooth نښه همدا کارونه کوي.

نور: [Bluetooth](bluetooth.html).

## 16. ستاسو dotfiles

Lepton ریښتیني تنظیماتي فایلونه لولي: ستاسو `~/.zshrc`، `~/.spacemacs`،
`~/.tmux.conf`، starship پرامپټ او `~/.gitconfig`.

```sh
keys                        # د تڼیو هره تړنه چې بار شوې
keys tmux
```

نور: [ستاسو dotfiles، پلي شوي](dotfiles.html).

## 17. نوې خپرونې ته لوړول

کله چې نوې خپرونه راووځي:

1. نوی ISO ډاونلوډ کړئ او د مجازي ماشین د **CD/DVD** ډرایو لپاره یې وټاکئ.
2. مجازي ماشین پیل کړئ، ننوځئ، او `sudo lepton-install` وچلوئ. دا ستاسو
   Lepton پیدا کوي او لوړوي یې.
3. `sudo poweroff`، ISO وباسئ او مجازي ماشین پیل کړئ.

یوازې `LEPTON-OS` بدلېږي: ستاسو فایلونه، اپلیکیشنونه، حسابونه او تنظیمات
پاتې کېږي. تاسو کولی شئ د Lepton له دننه هم د ډاونلوډ شوي ISO په مرسته
لوړونه وکړئ: `sudo lepton-install --iso lepton.iso`، بیا `sudo reboot`.

نور: [د Lepton تازه کول](updating.html).

## 18. Firefox

Firefox په ډیسکټاپ کې چلېږي. اوس یې نصب کړئ (شاوخوا 277 MB)، څو کله چې
هلته ورسېږئ، چمتو وي:

```sh
sudo app install firefox
```

د هغه لپاره مجازي ماشین ته 4 GB حافظه ورکړئ. دا ویډیو او غږ هم چلوي.

نور: [Firefox](firefox.html)، [نور اپلیکیشنونه](apps.html).

## 19. ډیسکټاپ

وروستی ګام: د Lepton ګرافیکي ډیسکټاپ، د ټاسک بار، آیکنونو او Start مېنو
سره. کله چې هلته ورسېږئ:

- په ډیسکټاپ کې پر **Terminal** دوه ځله کلیک وکړئ، یا **Alt+Return**
  کېکاږئ. د دې کتنې هر کمانډ د هغه په کړکیو کې کار کوي.
- پر **Firefox** دوه ځله کلیک وکړئ، یا د ټرمینل په یوه کړکۍ کې
  `firefox https://trylepton.app` وچلوئ.
- کړکۍ د سرلیک له پټیو ونیسئ او کش یې کړئ؛ **Alt+Tab** د هغو ترمنځ اوړي.
- **Start** (یا **C-Esc**) اپلیکیشنونه لري. ټاسک بار د ګړۍ تر څنګ د غږ
  کنټرول لري، او کله چې هارډویر یې شتون ولري، Wi-Fi او Bluetooth هم.
- **Print** په `~/Pictures` کې سکرین شاټ خوندي کوي (د Mac په کیبورډ
  **Super+Shift+3**)، او د ټرمینل په کړکۍ کې `screenshot` هم همدا کار کوي.
- د Start مېنو **Exit Desktop** بېرته کنسول ته ځي (**C-Alt-Backspace** هم
  همداسې)؛ هلته `sudo poweroff` Lepton بندوي.

[ډیسکټاپ](desktop.html) بشپړ لارښود لري، او ساده بڼه، `photon`، هم. اوس
ډیسکټاپ د مجازي ماشین له کړکۍ پیل کړئ (نه د SSH له ناستې):

```sh
classic
```

## وروسته چېرته؟

- [کمانډونه](commands.html): هر کمانډ او د هغه اختیارونه.
- [د تڼیو تړنې](keybindings.html): د اېډیټر، tmux او شیل تړنې.
- [محدودیتونه](limitations.html): هغه څه چې Lepton یې لا نه کوي.
