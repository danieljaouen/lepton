---
title: Tutorial
summary: Lawatan berpandu Lepton, dari but pertama hingga shell, penyunting, peranti USB, bunyi, Bluetooth, naik taraf, Firefox dan, akhir sekali, desktop.
lang: ms
name: Bahasa Melayu
toc: Di halaman ini
---

# Tutorial

Lawatan ini membawa anda melalui Lepton selangkah demi selangkah, daripada memuat turunnya hingga pemacu USB, bunyi, Bluetooth, naik taraf ke keluaran baharu, Firefox dan, sebagai langkah terakhir, desktop. Setiap pelajaran mempunyai arahan untuk dicuba. Taipkannya tepat seperti yang tertulis, kemudian ikuti pautan ke panduan penuh.

Baris yang bermula dengan `#` dalam contoh ialah ulasan: anda tidak perlu menaipnya. Di dalam Lepton, `help` menyenaraikan setiap arahan dan `man COMMAND` memaparkan halaman manualnya (halaman ini juga ada [di laman web](man.html)). Terdapat juga lawatan yang lebih ringkas yang boleh anda ikuti di dalam OS itu sendiri: `lepton-tutorial` ([pelajarannya](lepton-tutorial.html)).

## 1. Jalankan Lepton

Lepton berjalan dalam mesin maya pada Mac anda (ia dibina untuk Apple silicon dan mesin ARM 64-bit yang lain).

1. Muat turun ISO dari [halaman utama](../#download).
2. Dalam [UTM](https://mac.getutm.app/), cipta VM baharu: **Virtualize → Linux**, pilih ISO sebagai imej but, dan berikan memori 2 GB atau lebih (4 GB untuk Firefox).
3. Mulakannya. Selepas beberapa saat, anda akan berada di gesaan, dilog masuk sebagai `root`.

```sh
neofetch            # apa yang sedang anda jalankan
uname -a
ls /
```

Ini ialah sistem **langsung** (live): ia berjalan sepenuhnya dalam memori, jadi apa sahaja yang anda lakukan akan hilang apabila ia berhenti. Pelajaran seterusnya akan menyimpannya.

Selanjutnya: [Bermula](getting-started.html).

## 2. Pasang pada cakera

1. Hentikan VM dan tambah cakera: **Drives → New → VirtIO**, 4 GB atau lebih.
2. Mulakan VM dan jalankan:

   ```sh
   lepton-install
   ```

   Sahkan cakera, kemudian cipta akaun anda: nama pengguna dan kata laluan. (Cakera yang sudah mengandungi sistem lain akan mengekalkannya: sebaliknya, Lepton menawarkan partisyen kosong atau ruang bebas.)
3. Jalankan `poweroff`, keluarkan ISO (**CD/DVD → Clear**) dan mulakan VM semula.
4. Log masuk dengan nama pengguna dan kata laluan anda.

Cakera kini mempunyai dua partisyen: `LEPTON-OS`, iaitu Lepton itu sendiri, dan `LEPTON-DATA`, yang menyimpan direktori rumah, aplikasi dan tetapan anda. Keluaran baharu hanya menggantikan partisyen pertama (pelajaran 17).

Selanjutnya: [Pasang pada cakera](getting-started.html#install-to-a-disk).

## 3. Shell

Anda berada dalam `lsh`, shell Lepton. Ia berfungsi seperti zsh atau bash, dengan penyuntingan baris, sejarah, pelengkapan dan gesaan starship.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # paip
sleep 30 &                  # kerja latar belakang
jobs
history | tail
```

Tekan **Tab** untuk melengkapkan arahan dan nama fail, **↑** untuk sejarah, dan **C-r** untuk mencari dalam sejarah (seperti fzf: taip sebahagian daripada arahan, dan Enter membawanya kembali). Alias anda diambil daripada `~/.zshrc` anda.

Selanjutnya: [Shell](shell.html).

## 4. Fail dan penyunting

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # penyunting
```

`le` ialah penyunting gaya Spacemacs: anda bermula dalam mod normal. Tekan `o` untuk membuka baris baharu di bawah, taip sesuatu, tekan **Esc**, kemudian `:wq` untuk menyimpan dan keluar (atau **SPC f s** untuk menyimpan sahaja). `vi`, `vim` dan `emacs` juga memulakannya.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Selanjutnya: [Penyunting](editor.html).

## 5. Lebih lanjut tentang penyunting

`le` melakukan apa yang Vim lakukan, dan beberapa perkara yang Spacemacs lakukan:

- **Makro**: `qa` merakam, `q` berhenti, `@a` memainkan semula (`100@a` berhenti sendiri di baris terakhir). Makro disimpan: `le` yang seterusnya juga mempunyainya.
- **Blok visual**: `C-v` memilih lajur; `I` atau `A` menaip pada setiap baris serentak, dan `d`, `y`, `p` memotong dan menampal blok.
- **Daftar**: `"ayy` menyalin ke dalam daftar a, dan `"ap` menampalnya.
- **Tanda**: `ma` menandakan tempat itu, dan `'a` kembali ke situ.
- **Ganti di semua tempat**: `:%s/old/new/g` dalam fail; `SPC p R` merentas projek, dengan pengesahan pada setiap padanan (`y`, `n`, `!` untuk semua); `SPC f S` menyimpan setiap fail yang diubah.
- **Tetikus dan tampal**: klik untuk bergerak, seret untuk memilih, dan roda untuk menatal; Ctrl+Shift+V menampal tepat apa yang anda salin.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # kemudian cuba: gg C-v jj I# Esc
```

Selanjutnya: [Menyunting dalam le](editing.html).

## 6. tmux

`tmux` membahagikan skrin anda kepada tetingkap dan anak tetingkap, menggunakan `~/.tmux.conf` anda. Awalannya ialah **C-t**.

```sh
tmux
```

Kemudian cuba **C-t c** (tetingkap baharu: ia akan meminta nama), **C-t n** (tetingkap seterusnya), **C-t v** dan **C-t s** (bahagikan anak tetingkap sebelah-menyebelah, atau atas dan bawah), dan **C-t d** untuk menanggalkan sesi. `tmux attach` membawanya kembali.

Selanjutnya: [tmux](tmux.html).

## 7. Rangkaian dan Wi-Fi

Rangkaian VM berfungsi dengan sendirinya.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # pelayar web teks
```

Dengan penyesuai Wi-Fi USB yang disambungkan ke VM (menu **USB** dalam UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # meminta frasa laluan
wifi
```

Selanjutnya: [Rangkaian](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub dan SSH

```sh
ssh-keygen                      # kunci anda, ~/.ssh/id_ed25519
gh auth login                   # token GitHub
gh ssh-key add                  # muat naik kunci anda
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` membolehkan anda log masuk ke mesin anda sendiri dengan kunci yang sama.

Selanjutnya: [git dan GitHub](git.html), [SSH](ssh.html).

## 9. Elixir dan pakej

Arahan Lepton ditulis dalam Elixir, dan anda boleh menulis arahan anda sendiri.

```sh
iex                                           # Elixir, interaktif (C-d atau exit untuk keluar)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Selanjutnya: [Elixir](elixir.html), [Pakej](packages.html).

## 10. Perkhidmatan

`svc` memastikan program terus berjalan di latar belakang dan memulakannya semasa but.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c untuk berhenti mengikuti
sudo svc stop clock
```

Selanjutnya: [Perkhidmatan](services.html).

## 11. Pengguna dan sudo

Akaun anda menjalankan arahan pentadbiran dengan `sudo`, yang meminta kata laluan anda.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # akaun lain, yang boleh menggunakan sudo
sudo passwd sam
```

Selanjutnya: [Pengguna dan sudo](users.html).

## 12. Peranti USB, pemacu dan kad SD

Palamkan peranti ke Mac dan sambungkannya ke VM dari menu **USB** dalam UTM. Hab, papan kekunci dan tetikus berfungsi sebaik sahaja ia muncul.

```sh
usb                         # peranti USB, sebagai pepohon hab dan port
input                       # papan kekunci, tetikus, tablet
```

Pemacu kilat USB atau kad SD akan dilekapkan di bawah `/media` dalam masa sesaat dua, dan mendapat ikon pada desktop (pelajaran 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # kemudian cabutkannya
```

Selanjutnya: [Peranti USB](usb.html), [Pemacu dan kad SD](storage.html).

## 13. Lebih banyak paparan

Berikan VM paparan kedua (UTM: tambah **Display** dengan kad `virtio-gpu-pci`, bukan `virtio-ramfb`; lihat [paparan](displays.html)). Desktop akan merentas kedua-duanya. Di sana, dalam tetingkap terminal, `photon display` menyenaraikan paparan, `photon display mirror` menunjukkan gambar yang sama pada kedua-duanya dan `photon display extend` menjadikannya satu desktop semula. **Alt+Shift+Right** memindahkan tetingkap ke paparan seterusnya. Jika semuanya kelihatan terlalu besar pada satu paparan, `photon display scale 75 2` mengecilkannya pada paparan 2, dan `photon display scale 100 2` mengembalikannya seperti asal.

Selanjutnya: [Lebih daripada satu paparan](displays.html).

## 14. Bunyi

Berikan VM peranti bunyi (UTM: **Sound**), kemudian:

```sh
sound test                  # tiga not
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Pada desktop, kekunci kelantangan berfungsi, dan ikon pembesar suara pada bar tugas membuka kawalan kelantangan.

Selanjutnya: [Bunyi](sound.html).

## 15. Bluetooth

Dengan penyesuai Bluetooth USB yang disambungkan ke VM, letakkan papan kekunci, tetikus atau fon kepala dalam mod berpasangan, kemudian:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # mengikut nama atau alamat
bluetooth
```

Pada kali pertama, ini akan memasang sokongan Bluetooth (kira-kira 8 MB). Semasa memasangkan papan kekunci, satu nombor akan dipaparkan: taipkannya pada papan kekunci Bluetooth itu dan tekan Enter. Bunyi akan dimainkan melalui fon kepala yang telah dipasangkan.

Pada desktop, simbol Bluetooth pada bar tugas melakukan perkara yang sama.

Selanjutnya: [Bluetooth](bluetooth.html).

## 16. Dotfiles anda

Lepton membaca fail konfigurasi sebenar: `~/.zshrc`, `~/.spacemacs`, `~/.tmux.conf`, gesaan starship dan `~/.gitconfig` anda.

```sh
keys                        # setiap ikatan kekunci yang dimuatkan
keys tmux
```

Selanjutnya: [Dotfiles anda, digunakan](dotfiles.html).

## 17. Naik taraf ke keluaran baharu

Apabila keluaran baharu diterbitkan:

1. Muat turun ISO baharu dan pilihnya untuk pemacu **CD/DVD** VM.
2. Mulakan VM, log masuk, dan jalankan `sudo lepton-install`. Ia akan menemui Lepton anda dan menaik tarafnya.
3. Jalankan `sudo poweroff`, keluarkan ISO dan mulakan VM.

Hanya `LEPTON-OS` yang diganti: fail, aplikasi, akaun dan tetapan anda kekal. Anda juga boleh menaik taraf dari dalam Lepton dengan ISO yang telah dimuat turun: `sudo lepton-install --iso lepton.iso`, kemudian `sudo reboot`.

Selanjutnya: [Mengemas kini Lepton](updating.html).

## 18. Firefox

Firefox berjalan pada desktop. Pasangkannya sekarang (kira-kira 277 MB), supaya ia sedia apabila anda sampai ke sana:

```sh
sudo app install firefox
```

Berikan VM memori 4 GB untuknya. Ia juga boleh memainkan video dan bunyi.

Selanjutnya: [Firefox](firefox.html), [aplikasi lain](apps.html).

## 19. Desktop

Langkah terakhir: desktop grafik Lepton, dengan bar tugas, ikon dan menu Start. Sebaik sahaja anda sampai di sana:

- Dwiklik **Terminal** pada desktop, atau tekan **Alt+Return**. Setiap arahan dalam lawatan ini berfungsi dalam tetingkapnya.
- Dwiklik **Firefox**, atau jalankan `firefox https://trylepton.app` dalam tetingkap terminal.
- Seret tetingkap melalui bar tajuknya; **Alt+Tab** bertukar antara tetingkap.
- **Start** (atau **C-Esc**) mengandungi aplikasi. Bar tugas memaparkan kelantangan, serta Wi-Fi dan Bluetooth apabila ada perkakasan untuknya, di sebelah jam.
- **Print** menyimpan tangkapan skrin dalam `~/Pictures` (**Super+Shift+3** pada papan kekunci Mac), begitu juga `screenshot` dalam tetingkap terminal.
- **Exit Desktop** dalam menu Start membawa anda kembali ke konsol (begitu juga **C-Alt-Backspace**); di sana, `sudo poweroff` mematikan Lepton.

[Desktop](desktop.html) mengandungi panduan penuh, serta rupa yang lebih ringkas, `photon`. Sekarang mulakan desktop dari tetingkap VM (bukan dari sesi SSH):

```sh
classic
```

## Seterusnya

- [Arahan](commands.html): setiap arahan dan pilihannya.
- [Ikatan kekunci](keybindings.html): untuk penyunting, tmux dan shell.
- [Had](limitations.html): perkara yang belum dapat dilakukan oleh Lepton.
