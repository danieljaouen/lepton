---
title: មេរៀនណែនាំ
summary: ដំណើរណែនាំអំពី Lepton ជាជំហានៗ ចាប់ពីការ boot លើកដំបូង ទៅ shell កម្មវិធីកែអត្ថបទ ឧបករណ៍ USB សំឡេង Bluetooth ការដំឡើងកំណែថ្មី Firefox ហើយចុងក្រោយគឺ desktop។
lang: km
name: ខ្មែរ
toc: នៅលើទំព័រនេះ
---

# មេរៀនណែនាំ

ដំណើរនេះនាំអ្នកស្គាល់ Lepton ម្ដងមួយជំហាន ចាប់ពីការទាញយកវា រហូតដល់ USB drive សំឡេង Bluetooth ការដំឡើងទៅកំណែថ្មី Firefox ហើយជំហានចុងក្រោយគឺ desktop។ មេរៀននីមួយៗមានពាក្យបញ្ជាឱ្យអ្នកសាកល្បង។ វាយវាដូចដែលបានសរសេរ រួចចុចតំណដើម្បីអានការណែនាំពេញលេញ។

បន្ទាត់ដែលចាប់ផ្ដើមដោយ `#` ក្នុងឧទាហរណ៍ គឺជាមតិពន្យល់ (comment)៖ អ្នកមិនចាំបាច់វាយវាទេ។ នៅក្នុង Lepton `help` បង្ហាញបញ្ជីពាក្យបញ្ជាទាំងអស់ ហើយ `man COMMAND` បង្ហាញទំព័រសៀវភៅណែនាំ (manual page) របស់ពាក្យបញ្ជានោះ (មាន [នៅលើគេហទំព័រ](man.html) ផងដែរ)។ ក៏មានដំណើរណែនាំខ្លីជាងនេះ ដែលអ្នកអាចធ្វើនៅក្នុង OS ផ្ទាល់៖ `lepton-tutorial` ([មេរៀនរបស់វា](lepton-tutorial.html))។

## 1. ដំណើរការ Lepton

Lepton ដំណើរការក្នុងម៉ាស៊ីននិម្មិត (virtual machine) នៅលើ Mac របស់អ្នក (វាត្រូវបានបង្កើតឡើងសម្រាប់ Apple silicon និងម៉ាស៊ីន ARM 64-bit ផ្សេងទៀត)។

1. ទាញយក ISO ពី [ទំព័រដើម](../#download)។
2. នៅក្នុង [UTM](https://mac.getutm.app/) បង្កើត VM ថ្មី៖ **Virtualize → Linux** ជ្រើសរើស ISO ជា boot image ហើយផ្ដល់ memory 2 GB ឬច្រើនជាងនេះ (4 GB សម្រាប់ Firefox)។
3. ចាប់ផ្ដើមវា។ ប៉ុន្មានវិនាទីក្រោយមក អ្នកនឹងឃើញ prompt ដោយបានចូលជា `root` រួចហើយ។

```sh
neofetch            # អ្វីដែលអ្នកកំពុងដំណើរការ
uname -a
ls /
```

នេះគឺជា **ប្រព័ន្ធបណ្ដោះអាសន្ន** (live system)៖ វាដំណើរការទាំងស្រុងនៅក្នុង memory ដូច្នេះអ្វីៗដែលអ្នកធ្វើនឹងបាត់ទៅវិញនៅពេលវាឈប់។ មេរៀនបន្ទាប់នឹងរក្សាវាទុក។

បន្ថែមទៀត៖ [ចាប់ផ្ដើមប្រើ](getting-started.html)។

## 2. ដំឡើងវាលើថាស

1. បញ្ឈប់ VM ហើយបន្ថែមថាសមួយ៖ **Drives → New → VirtIO** ទំហំ 4 GB ឬច្រើនជាងនេះ។
2. ចាប់ផ្ដើម VM ហើយដំណើរការ៖

   ```sh
   lepton-install
   ```

   បញ្ជាក់ថាស រួចបង្កើតគណនីរបស់អ្នក៖ ឈ្មោះអ្នកប្រើ និងពាក្យសម្ងាត់។ (ថាសដែលមានប្រព័ន្ធផ្សេងទៀតនៅលើវា នឹងរក្សាប្រព័ន្ធទាំងនោះទុក៖ Lepton ផ្ដល់ជម្រើស partition ទទេ ឬទំហំទំនេរជំនួសវិញ។)
3. `poweroff` ដក ISO ចេញ (**CD/DVD → Clear**) ហើយចាប់ផ្ដើម VM ម្ដងទៀត។
4. ចូលដោយប្រើឈ្មោះអ្នកប្រើ និងពាក្យសម្ងាត់របស់អ្នក។

ឥឡូវនេះថាសមាន partition ពីរ៖ `LEPTON-OS` ដែលជា Lepton ផ្ទាល់ និង `LEPTON-DATA` ដែលផ្ទុក home កម្មវិធី និងការកំណត់របស់អ្នក។ កំណែថ្មីជំនួសតែ partition ទីមួយប៉ុណ្ណោះ (មេរៀន 17)។

បន្ថែមទៀត៖ [ដំឡើងលើថាស](getting-started.html#install-to-a-disk)។

## 3. Shell

អ្នកកំពុងនៅក្នុង `lsh` ដែលជា shell របស់ Lepton។ វាដំណើរការដូច zsh ឬ bash ដោយមានការកែបន្ទាត់ ប្រវត្តិ (history) ការបំពេញស្វ័យប្រវត្តិ (completion) និង prompt របស់ starship។

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # pipe
sleep 30 &                  # ការងារនៅផ្ទៃខាងក្រោយ (background job)
jobs
history | tail
```

ចុច **Tab** ដើម្បីបំពេញពាក្យបញ្ជា និងឈ្មោះឯកសារ **↑** សម្រាប់ប្រវត្តិ និង **C-r** ដើម្បីស្វែងរកក្នុងប្រវត្តិ (ដូច fzf៖ វាយផ្នែកខ្លះនៃពាក្យបញ្ជា ហើយ Enter នាំវាត្រឡប់មកវិញ)។ alias របស់អ្នកមកពី `~/.zshrc` របស់អ្នក។

បន្ថែមទៀត៖ [Shell](shell.html)។

## 4. ឯកសារ និងកម្មវិធីកែអត្ថបទ

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # កម្មវិធីកែអត្ថបទ
```

`le` គឺជាកម្មវិធីកែអត្ថបទបែប Spacemacs៖ អ្នកចាប់ផ្ដើមនៅក្នុង normal mode។ ចុច `o` ដើម្បីបើកបន្ទាត់ថ្មីនៅខាងក្រោម វាយអ្វីមួយ ចុច **Esc** រួច `:wq` ដើម្បីរក្សាទុក និងចាកចេញ (ឬ **SPC f s** ដើម្បីរក្សាទុក)។ `vi` `vim` និង `emacs` ក៏បើកវាដែរ។

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

បន្ថែមទៀត៖ [កម្មវិធីកែអត្ថបទ](editor.html)។

## 5. មុខងារបន្ថែមរបស់កម្មវិធីកែអត្ថបទ

`le` ធ្វើបានដូចអ្វីដែល Vim ធ្វើ និងមុខងារមួយចំនួនរបស់ Spacemacs៖

- **ម៉ាក្រូ (Macros)**៖ `qa` ចាប់ផ្ដើមថត `q` បញ្ឈប់ `@a` ចាក់ឡើងវិញ (`100@a` ឈប់ដោយខ្លួនឯងនៅបន្ទាត់ចុងក្រោយ)។ ម៉ាក្រូត្រូវបានរក្សាទុក៖ `le` លើកក្រោយក៏មានវាដែរ។
- **ជ្រើសរើសជាប្លុក (Visual block)**៖ `C-v` ជ្រើសរើសជាជួរឈរ; `I` ឬ `A` វាយលើគ្រប់បន្ទាត់ក្នុងពេលតែមួយ ហើយ `d` `y` `p` កាត់ និងបិទភ្ជាប់ជាប្លុក។
- **Register**៖ `"ayy` ចម្លងទៅក្នុង register a ហើយ `"ap` បិទភ្ជាប់វា។
- **សញ្ញាសម្គាល់ (Marks)**៖ `ma` សម្គាល់ទីតាំង ហើយ `'a` ត្រឡប់ទៅទីតាំងនោះវិញ។
- **ជំនួសគ្រប់កន្លែង**៖ `:%s/old/new/g` ក្នុងឯកសារ; `SPC p R` ពេញទាំង project ដោយសួរនៅរាល់កន្លែងដែលរកឃើញ (`y` `n` ឬ `!` សម្រាប់ទាំងអស់); `SPC f S` រក្សាទុកគ្រប់ឯកសារដែលបានកែប្រែ។
- **កណ្ដុរ និងការបិទភ្ជាប់**៖ ចុចដើម្បីផ្លាស់ទី អូសដើម្បីជ្រើសរើស កង់កណ្ដុររំកិលអេក្រង់; Ctrl+Shift+V បិទភ្ជាប់អ្វីដែលអ្នកបានចម្លងយ៉ាងពិតប្រាកដ។

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # បន្ទាប់មកសាកល្បង៖ gg C-v jj I# Esc
```

បន្ថែមទៀត៖ [ការកែអត្ថបទក្នុង le](editing.html)។

## 6. tmux

`tmux` បំបែកអេក្រង់របស់អ្នកជា window និង pane ដោយប្រើ `~/.tmux.conf` របស់អ្នក។ prefix គឺ **C-t**។

```sh
tmux
```

បន្ទាប់មកសាកល្បង **C-t c** (window ថ្មី៖ វាសួររកឈ្មោះ) **C-t n** (window បន្ទាប់) **C-t v** និង **C-t s** (បំបែក pane ឆ្វេងស្ដាំ ឬលើក្រោម) និង **C-t d** ដើម្បី detach។ `tmux attach` នាំវាត្រឡប់មកវិញ។

បន្ថែមទៀត៖ [tmux](tmux.html)។

## 7. បណ្ដាញ និង Wi-Fi

បណ្ដាញរបស់ VM ដំណើរការដោយខ្លួនឯង។

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # web browser បែបអក្សរ
```

ដោយមាន USB Wi-Fi adapter ដែលបានភ្ជាប់ទៅ VM (ម៉ឺនុយ **USB** របស់ UTM)៖

```sh
wifi scan
sudo wifi connect MyNetwork     # សួររកពាក្យសម្ងាត់ Wi-Fi
wifi
```

បន្ថែមទៀត៖ [បណ្ដាញ](networking.html) [Wi-Fi](wifi.html)។

## 8. git, GitHub និង SSH

```sh
ssh-keygen                      # key របស់អ្នក ~/.ssh/id_ed25519
gh auth login                   # token របស់ GitHub
gh ssh-key add                  # upload key របស់អ្នក
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` ចូលទៅម៉ាស៊ីនផ្ទាល់ខ្លួនរបស់អ្នក ដោយប្រើ key ដដែល។

បន្ថែមទៀត៖ [git និង GitHub](git.html) [SSH](ssh.html)។

## 9. Elixir និងកញ្ចប់ (packages)

ពាក្យបញ្ជារបស់ Lepton ត្រូវបានសរសេរជា Elixir ហើយអ្នកអាចសរសេរពាក្យបញ្ជាផ្ទាល់ខ្លួនបាន។

```sh
iex                                           # Elixir បែបអន្តរកម្ម (C-d ឬ exit ដើម្បីចាកចេញ)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

បន្ថែមទៀត៖ [Elixir](elixir.html) [កញ្ចប់](packages.html)។

## 10. សេវាកម្ម (Services)

`svc` រក្សាកម្មវិធីឱ្យដំណើរការនៅផ្ទៃខាងក្រោយ ហើយចាប់ផ្ដើមពួកវានៅពេល boot។

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c ដើម្បីឈប់តាមដាន
sudo svc stop clock
```

បន្ថែមទៀត៖ [សេវាកម្ម](services.html)។

## 11. អ្នកប្រើ និង sudo

គណនីរបស់អ្នកដំណើរការពាក្យបញ្ជាគ្រប់គ្រងប្រព័ន្ធដោយប្រើ `sudo` ដែលនឹងសួររកពាក្យសម្ងាត់របស់អ្នក។

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # គណនីមួយទៀត ដែលអាចប្រើ sudo បាន
sudo passwd sam
```

បន្ថែមទៀត៖ [អ្នកប្រើ និង sudo](users.html)។

## 12. ឧបករណ៍ USB, drive និងកាត SD

ដោតឧបករណ៍ទៅក្នុង Mac ហើយភ្ជាប់វាទៅ VM ពីម៉ឺនុយ **USB** របស់ UTM។ Hub ក្ដារចុច និងកណ្ដុរ ដំណើរការភ្លាមៗនៅពេលវាលេចឡើង។

```sh
usb                         # ឧបករណ៍ USB ជាមែកធាងនៃ hub និង port
input                       # ក្ដារចុច កណ្ដុរ tablet
```

USB stick ឬកាត SD ត្រូវបាន mount នៅក្រោម `/media` ក្នុងរយៈពេលមួយ ឬពីរវិនាទី ហើយមាន icon នៅលើ desktop (មេរៀន 19)៖

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # បន្ទាប់មកដកវាចេញ
```

បន្ថែមទៀត៖ [ឧបករណ៍ USB](usb.html) [Drive និងកាត SD](storage.html)។

## 13. អេក្រង់បន្ថែម

ផ្ដល់អេក្រង់ទីពីរដល់ VM (UTM៖ បន្ថែម **Display** ដែលកាតរបស់វាគឺ `virtio-gpu-pci` មិនមែន `virtio-ramfb` ទេ; សូមមើល [អេក្រង់](displays.html))។ desktop លាតសន្ធឹងលើអេក្រង់ទាំងពីរ។ នៅទីនោះ ក្នុង terminal window មួយ `photon display` បង្ហាញបញ្ជីអេក្រង់ `photon display mirror` បង្ហាញរូបភាពដូចគ្នានៅលើអេក្រង់ទាំងពីរ ហើយ `photon display extend` ធ្វើឱ្យវាក្លាយជា desktop តែមួយវិញ។ **Alt+Shift+Right** ផ្លាស់ទី window ទៅអេក្រង់បន្ទាប់។ ប្រសិនបើអ្វីៗមើលទៅធំពេកនៅលើអេក្រង់ណាមួយ `photon display scale 75 2` ធ្វើឱ្យវាតូចជាងមុននៅលើអេក្រង់ 2 ហើយ `photon display scale 100 2` ដាក់វាត្រឡប់ដូចដើមវិញ។

បន្ថែមទៀត៖ [អេក្រង់ច្រើនជាងមួយ](displays.html)។

## 14. សំឡេង

ផ្ដល់ឧបករណ៍សំឡេងដល់ VM (UTM៖ **Sound**) បន្ទាប់មក៖

```sh
sound test                  # សំឡេងណូតបី
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

នៅលើ desktop គ្រាប់ចុចកម្រិតសំឡេងដំណើរការ ហើយរូបឧបករណ៍បំពងសំឡេងនៅលើ taskbar បើកផ្ទាំងកែកម្រិតសំឡេង។

បន្ថែមទៀត៖ [សំឡេង](sound.html)។

## 15. Bluetooth

ដោយមាន USB Bluetooth adapter ដែលបានភ្ជាប់ទៅ VM សូមដាក់ក្ដារចុច កណ្ដុរ ឬកាសស្ដាប់ ឱ្យចូលរបៀបផ្គូផ្គង (pairing mode) បន្ទាប់មក៖

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # តាមឈ្មោះ ឬអាសយដ្ឋាន
bluetooth
```

នៅលើកដំបូង ពាក្យបញ្ជានេះនឹងដំឡើងការគាំទ្រ Bluetooth (ប្រហែល 8 MB)។ ពេលផ្គូផ្គងក្ដារចុច វានឹងបង្ហាញលេខមួយ៖ វាយលេខនោះនៅលើក្ដារចុច Bluetooth ហើយចុច Enter។ កាសស្ដាប់ដែលបានផ្គូផ្គងនឹងក្លាយជាកន្លែងដែលសំឡេងចាក់ចេញ។

នៅលើ desktop រូបសញ្ញា Bluetooth នៅក្នុង taskbar ធ្វើកិច្ចការដូចគ្នានេះ។

បន្ថែមទៀត៖ [Bluetooth](bluetooth.html)។

## 16. Dotfiles របស់អ្នក

Lepton អានឯកសារកំណត់រចនាសម្ព័ន្ធពិតៗ៖ `~/.zshrc` `~/.spacemacs` `~/.tmux.conf` prompt របស់ starship និង `~/.gitconfig` របស់អ្នក។

```sh
keys                        # រាល់ key binding ដែលបានផ្ទុក
keys tmux
```

បន្ថែមទៀត៖ [Dotfiles របស់អ្នក ដែលត្រូវបានអនុវត្ត](dotfiles.html)។

## 17. ដំឡើងទៅកំណែថ្មី

នៅពេលកំណែថ្មីចេញ៖

1. ទាញយក ISO ថ្មី ហើយជ្រើសរើសវាសម្រាប់ drive **CD/DVD** របស់ VM។
2. ចាប់ផ្ដើម VM ចូលប្រើ ហើយដំណើរការ `sudo lepton-install`។ វានឹងរក Lepton របស់អ្នក ហើយដំឡើងវាទៅកំណែថ្មី។
3. `sudo poweroff` ដក ISO ចេញ ហើយចាប់ផ្ដើម VM។

មានតែ `LEPTON-OS` ប៉ុណ្ណោះដែលត្រូវបានជំនួស៖ ឯកសារ កម្មវិធី គណនី និងការកំណត់របស់អ្នកនៅដដែល។ អ្នកក៏អាចដំឡើងកំណែថ្មីពីក្នុង Lepton ដោយប្រើ ISO ដែលបានទាញយក៖ `sudo lepton-install --iso lepton.iso` បន្ទាប់មក `sudo reboot`។

បន្ថែមទៀត៖ [ការធ្វើបច្ចុប្បន្នភាព Lepton](updating.html)។

## 18. Firefox

Firefox ដំណើរការនៅលើ desktop។ ដំឡើងវាឥឡូវនេះ (ប្រហែល 277 MB) ដើម្បីឱ្យវារួចរាល់នៅពេលអ្នកទៅដល់ទីនោះ៖

```sh
sudo app install firefox
```

ផ្ដល់ memory 4 GB ដល់ VM សម្រាប់វា។ វាក៏ចាក់វីដេអូ និងសំឡេងបានដែរ។

បន្ថែមទៀត៖ [Firefox](firefox.html) [កម្មវិធីផ្សេងទៀត](apps.html)។

## 19. Desktop

ជំហានចុងក្រោយ៖ desktop ក្រាហ្វិករបស់ Lepton ដែលមាន taskbar icon និងម៉ឺនុយ Start។ នៅពេលអ្នកទៅដល់ទីនោះ៖

- ចុចពីរដងលើ **Terminal** នៅលើ desktop ឬចុច **Alt+Return**។ រាល់ពាក្យបញ្ជានៃដំណើរនេះ ដំណើរការក្នុង window របស់វា។
- ចុចពីរដងលើ **Firefox** ឬដំណើរការ `firefox https://trylepton.app` ក្នុង terminal window។
- អូស window ដោយចាប់របារចំណងជើង (title bar); **Alt+Tab** ប្ដូររវាង window ទាំងនោះ។
- **Start** (ឬ **C-Esc**) មានកម្មវិធីទាំងអស់។ taskbar មានកម្រិតសំឡេង ព្រមទាំង Wi-Fi និង Bluetooth នៅពេលមាន hardware សម្រាប់វា នៅក្បែរនាឡិកា។
- **Print** រក្សាទុករូបថតអេក្រង់ក្នុង `~/Pictures` (**Super+Shift+3** នៅលើក្ដារចុច Mac) ហើយ `screenshot` ក្នុង terminal window ក៏ធ្វើដូចគ្នាដែរ។
- **Exit Desktop** ក្នុងម៉ឺនុយ Start ត្រឡប់ទៅ console វិញ (**C-Alt-Backspace** ក៏ធ្វើដូចគ្នា); `sudo poweroff` នៅទីនោះបិទ Lepton។

[Desktop](desktop.html) មានការណែនាំពេញលេញ និងរូបរាងសាមញ្ញជាងនេះ គឺ `photon`។ ឥឡូវនេះ ចាប់ផ្ដើម desktop ពី window របស់ VM (មិនមែនពី SSH session ទេ)៖

```sh
classic
```

## ជំហានបន្ទាប់

- [ពាក្យបញ្ជា](commands.html)៖ រាល់ពាក្យបញ្ជា និងជម្រើសរបស់វា។
- [គ្រាប់ចុចផ្លូវកាត់ (Key bindings)](keybindings.html)៖ របស់កម្មវិធីកែអត្ថបទ tmux និង shell។
- [ដែនកំណត់](limitations.html)៖ អ្វីដែល Lepton មិនទាន់ធ្វើបាន។
