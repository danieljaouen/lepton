---
title: ບົດສອນ
summary: ພາທ່ານຮູ້ຈັກ Lepton ເທື່ອລະຂັ້ນ, ຕັ້ງແຕ່ການບູດຄັ້ງທຳອິດ ໄປຫາ shell, ຕົວແກ້ໄຂຂໍ້ຄວາມ, ອຸປະກອນ USB, ສຽງ, Bluetooth, ການອັບເກຣດ, Firefox ແລະ ສຸດທ້າຍແມ່ນ desktop.
lang: lo
name: ລາວ
toc: ໃນໜ້ານີ້
---

# ບົດສອນ

ບົດສອນນີ້ຈະພາທ່ານຮູ້ຈັກ Lepton ເທື່ອລະຂັ້ນ, ຕັ້ງແຕ່ການດາວໂຫຼດ ໄປຈົນເຖິງ USB drive, ສຽງ, Bluetooth, ການອັບເກຣດເປັນລຸ້ນໃໝ່, Firefox ແລະ ຂັ້ນຕອນສຸດທ້າຍແມ່ນ desktop. ແຕ່ລະບົດມີຄຳສັ່ງໃຫ້ທົດລອງ. ພິມຕາມທີ່ຂຽນໄວ້, ແລ້ວກົດລິ້ງເພື່ອອ່ານຄູ່ມືສະບັບເຕັມ.

ແຖວທີ່ຂຶ້ນຕົ້ນດ້ວຍ `#` ໃນຕົວຢ່າງແມ່ນຄຳອະທິບາຍ (comment): ທ່ານບໍ່ຕ້ອງພິມມັນ. ພາຍໃນ Lepton, `help` ຈະສະແດງລາຍການຄຳສັ່ງທັງໝົດ ແລະ `man COMMAND` ຈະສະແດງໜ້າຄູ່ມື (manual page) ຂອງຄຳສັ່ງນັ້ນ (ມີ [ຢູ່ໃນເວັບໄຊ](man.html) ນຳ). ຍັງມີບົດແນະນຳທີ່ສັ້ນກວ່ານີ້ ທີ່ທ່ານສາມາດເຮັດໄດ້ພາຍໃນ OS ເອງ: `lepton-tutorial` ([ບົດຮຽນຂອງມັນ](lepton-tutorial.html)).

## 1. ເປີດໃຊ້ Lepton

Lepton ເຮັດວຽກຢູ່ໃນ virtual machine ເທິງ Mac ຂອງທ່ານ (ມັນຖືກສ້າງມາສຳລັບ Apple silicon ແລະ ເຄື່ອງ ARM 64-bit ອື່ນໆ).

1. ດາວໂຫຼດ ISO ຈາກ [ໜ້າຫຼັກ](../#download).
2. ໃນ [UTM](https://mac.getutm.app/), ສ້າງ VM ໃໝ່: **Virtualize → Linux**, ເລືອກ ISO ເປັນ boot image, ແລະ ໃຫ້ RAM 2 GB ຂຶ້ນໄປ (4 GB ສຳລັບ Firefox).
3. ເປີດມັນ. ຫຼັງຈາກບໍ່ເທົ່າໃດວິນາທີ ທ່ານຈະເຫັນ prompt, ໂດຍເຂົ້າລະບົບເປັນ `root` ແລ້ວ.

```sh
neofetch            # ສິ່ງທີ່ທ່ານກຳລັງໃຊ້ຢູ່
uname -a
ls /
```

ນີ້ແມ່ນ **ລະບົບຊົ່ວຄາວ** (live system): ມັນເຮັດວຽກຢູ່ໃນໜ່ວຍຄວາມຈຳທັງໝົດ, ສະນັ້ນທຸກຢ່າງທີ່ທ່ານເຮັດຈະຫາຍໄປເມື່ອມັນປິດ. ບົດຕໍ່ໄປຈະເກັບມັນໄວ້.

ເພີ່ມເຕີມ: [ເລີ່ມຕົ້ນໃຊ້ງານ](getting-started.html).

## 2. ຕິດຕັ້ງລົງດິສກ໌

1. ປິດ VM ແລະ ເພີ່ມດິສກ໌: **Drives → New → VirtIO**, 4 GB ຂຶ້ນໄປ.
2. ເປີດ VM ແລະ ແລ່ນ:

   ```sh
   lepton-install
   ```

   ຢືນຢັນດິສກ໌, ແລ້ວສ້າງບັນຊີຂອງທ່ານ: ຊື່ຜູ້ໃຊ້ ແລະ ລະຫັດຜ່ານ. (ດິສກ໌ທີ່ມີລະບົບອື່ນຢູ່ແລ້ວຈະເກັບລະບົບເຫຼົ່ານັ້ນໄວ້: Lepton ຈະສະເໜີ partition ຫວ່າງ ຫຼື ພື້ນທີ່ວ່າງແທນ.)
3. `poweroff`, ເອົາ ISO ອອກ (**CD/DVD → Clear**) ແລະ ເປີດ VM ອີກຄັ້ງ.
4. ເຂົ້າລະບົບດ້ວຍຊື່ຜູ້ໃຊ້ ແລະ ລະຫັດຜ່ານຂອງທ່ານ.

ຕອນນີ້ດິສກ໌ມີສອງ partition: `LEPTON-OS`, ເຊິ່ງແມ່ນ Lepton ເອງ, ແລະ `LEPTON-DATA`, ເຊິ່ງເກັບ home, ແອັບ ແລະ ການຕັ້ງຄ່າຂອງທ່ານ. ລຸ້ນໃໝ່ຈະແທນທີ່ສະເພາະ partition ທຳອິດເທົ່ານັ້ນ (ບົດທີ 17).

ເພີ່ມເຕີມ: [ຕິດຕັ້ງລົງດິສກ໌](getting-started.html#install-to-a-disk).

## 3. Shell

ທ່ານກຳລັງຢູ່ໃນ `lsh`, shell ຂອງ Lepton. ມັນເຮັດວຽກຄືກັບ zsh ຫຼື bash, ມີການແກ້ໄຂແຖວຄຳສັ່ງ, ປະຫວັດ (history), ການເຕີມຄຳອັດຕະໂນມັດ (completion) ແລະ prompt ຂອງ starship.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # pipe
sleep 30 &                  # ວຽກທີ່ແລ່ນຢູ່ເບື້ອງຫຼັງ (background job)
jobs
history | tail
```

ກົດ **Tab** ເພື່ອເຕີມຄຳສັ່ງ ແລະ ຊື່ໄຟລ໌, **↑** ສຳລັບປະຫວັດ, ແລະ **C-r** ເພື່ອຄົ້ນຫາໃນປະຫວັດ (ແບບ fzf: ພິມບາງສ່ວນຂອງຄຳສັ່ງ, ກົດ Enter ເພື່ອເອີ້ນມັນຄືນ). alias ຂອງທ່ານມາຈາກ `~/.zshrc` ຂອງທ່ານ.

ເພີ່ມເຕີມ: [Shell](shell.html).

## 4. ໄຟລ໌ ແລະ ຕົວແກ້ໄຂຂໍ້ຄວາມ

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # ຕົວແກ້ໄຂຂໍ້ຄວາມ
```

`le` ແມ່ນຕົວແກ້ໄຂຂໍ້ຄວາມແບບ Spacemacs: ທ່ານເລີ່ມຕົ້ນໃນ normal mode. ກົດ `o` ເພື່ອເປີດແຖວໃໝ່ຂ້າງລຸ່ມ, ພິມບາງຢ່າງ, ກົດ **Esc**, ແລ້ວ `:wq` ເພື່ອບັນທຶກ ແລະ ອອກ (ຫຼື **SPC f s** ເພື່ອບັນທຶກ). `vi`, `vim` ແລະ `emacs` ກໍເປີດມັນໄດ້ຄືກັນ.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

ເພີ່ມເຕີມ: [ຕົວແກ້ໄຂຂໍ້ຄວາມ](editor.html).

## 5. ຄວາມສາມາດເພີ່ມເຕີມຂອງຕົວແກ້ໄຂ

`le` ເຮັດໄດ້ທຸກຢ່າງທີ່ Vim ເຮັດ, ແລະ ບາງຢ່າງທີ່ Spacemacs ເຮັດ:

- **ມາໂຄຣ (Macros)**: `qa` ເລີ່ມບັນທຶກ, `q` ຢຸດ, `@a` ຫຼິ້ນຄືນ (`100@a` ຈະຢຸດເອງທີ່ແຖວສຸດທ້າຍ). ມາໂຄຣຖືກບັນທຶກໄວ້: `le` ຄັ້ງຕໍ່ໄປກໍມີມັນຄືກັນ.
- **ເລືອກເປັນບລັອກ (Visual block)**: `C-v` ເລືອກເປັນຖັນ; `I` ຫຼື `A` ພິມໃສ່ທຸກແຖວພ້ອມກັນ, `d`, `y`, `p` ຕັດ ແລະ ວາງເປັນບລັອກ.
- **Register**: `"ayy` ສຳເນົາໃສ່ register a, `"ap` ວາງມັນ.
- **ເຄື່ອງໝາຍ (Marks)**: `ma` ໝາຍຕຳແໜ່ງໄວ້, `'a` ກັບໄປຫາຕຳແໜ່ງນັ້ນ.
- **ແທນທີ່ທຸກບ່ອນ**: `:%s/old/new/g` ໃນໄຟລ໌; `SPC p R` ທົ່ວທັງໂປຣເຈັກ, ໂດຍຖາມທຸກບ່ອນທີ່ພົບ (`y`, `n`, `!` ສຳລັບທັງໝົດ); `SPC f S` ບັນທຶກທຸກໄຟລ໌ທີ່ມີການປ່ຽນແປງ.
- **ເມົາສ໌ ແລະ ການວາງ**: ຄລິກເພື່ອຍ້າຍ, ລາກເພື່ອເລືອກ, ໝຸນລໍ້ເມົາສ໌ເພື່ອເລື່ອນ; Ctrl+Shift+V ວາງສິ່ງທີ່ທ່ານສຳເນົາໄວ້ແບບຕົງທຸກຕົວອັກສອນ.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # ແລ້ວລອງ: gg C-v jj I# Esc
```

ເພີ່ມເຕີມ: [ການແກ້ໄຂໃນ le](editing.html).

## 6. tmux

`tmux` ແບ່ງໜ້າຈໍຂອງທ່ານເປັນ window ແລະ pane, ໂດຍໃຊ້ `~/.tmux.conf` ຂອງທ່ານ. prefix ແມ່ນ **C-t**.

```sh
tmux
```

ແລ້ວລອງ **C-t c** (window ໃໝ່: ມັນຈະຖາມຊື່), **C-t n** (window ຖັດໄປ), **C-t v** ແລະ **C-t s** (ແບ່ງ pane ຊ້າຍ-ຂວາ ຫຼື ເທິງ-ລຸ່ມ), ແລະ **C-t d** ເພື່ອ detach. `tmux attach` ຈະເອີ້ນມັນກັບຄືນມາ.

ເພີ່ມເຕີມ: [tmux](tmux.html).

## 7. ເຄືອຂ່າຍ ແລະ Wi-Fi

ເຄືອຂ່າຍຂອງ VM ເຮັດວຽກໄດ້ເອງ.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # ເວັບບຣາວເຊີແບບຂໍ້ຄວາມ
```

ເມື່ອມີ USB Wi-Fi adapter ທີ່ສົ່ງຕໍ່ໃຫ້ VM (ເມນູ **USB** ຂອງ UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # ຈະຖາມລະຫັດຜ່ານ Wi-Fi
wifi
```

ເພີ່ມເຕີມ: [ເຄືອຂ່າຍ](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub ແລະ SSH

```sh
ssh-keygen                      # key ຂອງທ່ານ, ~/.ssh/id_ed25519
gh auth login                   # token ຂອງ GitHub
gh ssh-key add                  # ອັບໂຫຼດ key ຂອງທ່ານ
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` ເຂົ້າລະບົບເຄື່ອງຂອງທ່ານເອງດ້ວຍ key ດຽວກັນ.

ເພີ່ມເຕີມ: [git ແລະ GitHub](git.html), [SSH](ssh.html).

## 9. Elixir ແລະ ແພັກເກດ

ຄຳສັ່ງຂອງ Lepton ຂຽນດ້ວຍ Elixir, ແລະ ທ່ານສາມາດຂຽນຄຳສັ່ງຂອງທ່ານເອງໄດ້.

```sh
iex                                           # Elixir ແບບໂຕ້ຕອບ (C-d ຫຼື exit ເພື່ອອອກ)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

ເພີ່ມເຕີມ: [Elixir](elixir.html), [ແພັກເກດ](packages.html).

## 10. ບໍລິການ (Services)

`svc` ເຮັດໃຫ້ໂປຣແກຣມແລ່ນຢູ່ເບື້ອງຫຼັງຕະຫຼອດ ແລະ ເລີ່ມພວກມັນຕອນບູດ.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c ເພື່ອຢຸດຕິດຕາມ
sudo svc stop clock
```

ເພີ່ມເຕີມ: [ບໍລິການ](services.html).

## 11. ຜູ້ໃຊ້ ແລະ sudo

ບັນຊີຂອງທ່ານແລ່ນຄຳສັ່ງຂອງຜູ້ດູແລລະບົບດ້ວຍ `sudo`, ເຊິ່ງຈະຖາມລະຫັດຜ່ານຂອງທ່ານ.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # ບັນຊີອື່ນ, ທີ່ສາມາດໃຊ້ sudo ໄດ້
sudo passwd sam
```

ເພີ່ມເຕີມ: [ຜູ້ໃຊ້ ແລະ sudo](users.html).

## 12. ອຸປະກອນ USB, ໄດຣຟ໌ ແລະ ບັດ SD

ສຽບອຸປະກອນເຂົ້າ Mac ແລະ ສົ່ງຕໍ່ໃຫ້ VM ຈາກເມນູ **USB** ຂອງ UTM. Hub, ຄີບອດ ແລະ ເມົາສ໌ ໃຊ້ໄດ້ທັນທີທີ່ພວກມັນປາກົດ.

```sh
usb                         # ອຸປະກອນ USB, ເປັນແຜນຜັງຕົ້ນໄມ້ຂອງ hub ແລະ port
input                       # ຄີບອດ, ເມົາສ໌, ແທັບເລັດ
```

USB stick ຫຼື ບັດ SD ຈະຖືກ mount ໄວ້ທີ່ `/media` ພາຍໃນໜຶ່ງຫາສອງວິນາທີ, ແລະ ຈະມີໄອຄອນຢູ່ເທິງ desktop (ບົດທີ 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # ແລ້ວຖອດມັນອອກ
```

ເພີ່ມເຕີມ: [ອຸປະກອນ USB](usb.html), [ໄດຣຟ໌ ແລະ ບັດ SD](storage.html).

## 13. ໜ້າຈໍເພີ່ມເຕີມ

ໃຫ້ VM ມີໜ້າຈໍທີສອງ (UTM: ເພີ່ມ **Display** ທີ່ການ໌ດເປັນ `virtio-gpu-pci`, ບໍ່ແມ່ນ `virtio-ramfb`; ເບິ່ງ [ໜ້າຈໍ](displays.html)). desktop ຈະຂະຫຍາຍໄປທັງສອງໜ້າຈໍ. ຢູ່ທີ່ນັ້ນ, ໃນ terminal window, `photon display` ສະແດງລາຍການໜ້າຈໍ, `photon display mirror` ສະແດງພາບດຽວກັນເທິງທັງສອງໜ້າຈໍ ແລະ `photon display extend` ເຮັດໃຫ້ພວກມັນກັບມາເປັນ desktop ດຽວກັນອີກຄັ້ງ. **Alt+Shift+Right** ຍ້າຍ window ໄປໜ້າຈໍຖັດໄປ. ຖ້າສິ່ງຕ່າງໆເບິ່ງໃຫຍ່ເກີນໄປໃນໜ້າຈໍໃດໜຶ່ງ, `photon display scale 75 2` ຈະເຮັດໃຫ້ພວກມັນນ້ອຍລົງໃນໜ້າຈໍ 2, ແລະ `photon display scale 100 2` ຈະປັບກັບຄືນຄືເກົ່າ.

ເພີ່ມເຕີມ: [ຫຼາຍກວ່າໜຶ່ງໜ້າຈໍ](displays.html).

## 14. ສຽງ

ໃຫ້ VM ມີອຸປະກອນສຽງ (UTM: **Sound**), ແລ້ວ:

```sh
sound test                  # ສຽງໂນ້ດສາມຕົວ
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

ເທິງ desktop, ປຸ່ມປັບສຽງໃຊ້ໄດ້, ແລະ ໄອຄອນລຳໂພງໃນ taskbar ຈະເປີດຕົວປັບລະດັບສຽງ.

ເພີ່ມເຕີມ: [ສຽງ](sound.html).

## 15. Bluetooth

ເມື່ອມີ USB Bluetooth adapter ທີ່ສົ່ງຕໍ່ໃຫ້ VM, ໃຫ້ຕັ້ງຄີບອດ, ເມົາສ໌ ຫຼື ຫູຟັງ ເຂົ້າສູ່ໂໝດຈັບຄູ່ (pairing mode), ແລ້ວ:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # ຕາມຊື່ ຫຼື ທີ່ຢູ່
bluetooth
```

ຄັ້ງທຳອິດ, ຄຳສັ່ງນີ້ຈະຕິດຕັ້ງການຮອງຮັບ Bluetooth (ປະມານ 8 MB). ເມື່ອຈັບຄູ່ຄີບອດ ຈະມີຕົວເລກສະແດງຂຶ້ນ: ພິມມັນເທິງຄີບອດ Bluetooth ແລ້ວກົດ Enter. ຫູຟັງທີ່ຈັບຄູ່ແລ້ວຈະກາຍເປັນບ່ອນທີ່ສຽງຫຼິ້ນອອກ.

ເທິງ desktop, ສັນຍາລັກ Bluetooth ໃນ taskbar ກໍເຮັດສິ່ງດຽວກັນນີ້ໄດ້.

ເພີ່ມເຕີມ: [Bluetooth](bluetooth.html).

## 16. Dotfiles ຂອງທ່ານ

Lepton ອ່ານໄຟລ໌ການຕັ້ງຄ່າແທ້ໆຂອງທ່ານ: `~/.zshrc`, `~/.spacemacs`, `~/.tmux.conf`, prompt ຂອງ starship ແລະ `~/.gitconfig`.

```sh
keys                        # ທຸກ key binding ທີ່ຖືກໂຫຼດ
keys tmux
```

ເພີ່ມເຕີມ: [ນຳໃຊ້ dotfiles ຂອງທ່ານ](dotfiles.html).

## 17. ອັບເກຣດເປັນລຸ້ນໃໝ່

ເມື່ອມີລຸ້ນໃໝ່ອອກມາ:

1. ດາວໂຫຼດ ISO ໃໝ່ ແລະ ເລືອກມັນສຳລັບໄດຣຟ໌ **CD/DVD** ຂອງ VM.
2. ເປີດ VM, ເຂົ້າລະບົບ, ແລະ ແລ່ນ `sudo lepton-install`. ມັນຈະຊອກຫາ Lepton ຂອງທ່ານ ແລະ ອັບເກຣດມັນ.
3. `sudo poweroff`, ເອົາ ISO ອອກ ແລະ ເປີດ VM.

ມີແຕ່ `LEPTON-OS` ເທົ່ານັ້ນທີ່ຖືກແທນທີ່: ໄຟລ໌, ແອັບ, ບັນຊີ ແລະ ການຕັ້ງຄ່າຂອງທ່ານຍັງຢູ່ຄືເກົ່າ. ທ່ານຍັງສາມາດອັບເກຣດຈາກພາຍໃນ Lepton ດ້ວຍ ISO ທີ່ດາວໂຫຼດມາ: `sudo lepton-install --iso lepton.iso`, ແລ້ວ `sudo reboot`.

ເພີ່ມເຕີມ: [ການອັບເດດ Lepton](updating.html).

## 18. Firefox

Firefox ແລ່ນເທິງ desktop. ຕິດຕັ້ງມັນດຽວນີ້ (ປະມານ 277 MB), ເພື່ອໃຫ້ມັນພ້ອມໃຊ້ເມື່ອທ່ານໄປເຖິງ:

```sh
sudo app install firefox
```

ໃຫ້ RAM 4 GB ແກ່ VM ສຳລັບມັນ. ມັນຍັງຫຼິ້ນວິດີໂອ ແລະ ສຽງໄດ້ນຳ.

ເພີ່ມເຕີມ: [Firefox](firefox.html), [ແອັບອື່ນໆ](apps.html).

## 19. Desktop

ຂັ້ນຕອນສຸດທ້າຍ: desktop ແບບກຣາຟິກຂອງ Lepton, ມີ taskbar, ໄອຄອນ ແລະ ເມນູ Start. ເມື່ອທ່ານໄປເຖິງແລ້ວ:

- ຄລິກສອງເທື່ອທີ່ **Terminal** ເທິງ desktop, ຫຼື ກົດ **Alt+Return**. ທຸກຄຳສັ່ງໃນບົດສອນນີ້ໃຊ້ໄດ້ໃນ window ຂອງມັນ.
- ຄລິກສອງເທື່ອທີ່ **Firefox**, ຫຼື ແລ່ນ `firefox https://trylepton.app` ໃນ terminal window.
- ລາກ window ດ້ວຍແຖບຫົວຂໍ້ (title bar); **Alt+Tab** ສະຫຼັບລະຫວ່າງພວກມັນ.
- **Start** (ຫຼື **C-Esc**) ມີແອັບທັງໝົດ. taskbar ມີຕົວປັບລະດັບສຽງ, ແລະ Wi-Fi ກັບ Bluetooth ເມື່ອມີຮາດແວສຳລັບພວກມັນ, ຢູ່ຂ້າງໂມງ.
- **Print** ບັນທຶກພາບໜ້າຈໍໄວ້ໃນ `~/Pictures` (**Super+Shift+3** ເທິງຄີບອດ Mac), ແລະ `screenshot` ໃນ terminal window ກໍເຮັດໄດ້ຄືກັນ.
- **Exit Desktop** ໃນເມນູ Start ຈະກັບໄປຫາ console (**C-Alt-Backspace** ກໍເຊັ່ນກັນ); `sudo poweroff` ຢູ່ທີ່ນັ້ນຈະປິດ Lepton.

[Desktop](desktop.html) ມີຄູ່ມືສະບັບເຕັມ, ແລະ ໜ້າຕາແບບລຽບງ່າຍກວ່າ, `photon`. ຕອນນີ້ເລີ່ມ desktop ຈາກ window ຂອງ VM (ບໍ່ແມ່ນຈາກ SSH session):

```sh
classic
```

## ຂັ້ນຕໍ່ໄປ

- [ຄຳສັ່ງ](commands.html): ທຸກຄຳສັ່ງ ແລະ ຕົວເລືອກຂອງມັນ.
- [ປຸ່ມລັດ (Key bindings)](keybindings.html): ຂອງຕົວແກ້ໄຂ, tmux ແລະ shell.
- [ຂໍ້ຈຳກັດ](limitations.html): ສິ່ງທີ່ Lepton ຍັງເຮັດບໍ່ໄດ້.
