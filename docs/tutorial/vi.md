---
title: Hướng dẫn
summary: Một chuyến tham quan Lepton có hướng dẫn, từ lần khởi động đầu tiên đến shell, trình soạn thảo, thiết bị USB, âm thanh, Bluetooth, nâng cấp, Firefox và cuối cùng là màn hình nền.
lang: vi
name: Tiếng Việt
toc: Trên trang này
---

# Hướng dẫn

Chuyến tham quan này đưa bạn đi qua Lepton từng bước một, từ lúc tải về đến ổ USB, âm thanh, Bluetooth, nâng cấp lên bản phát hành mới, Firefox và, ở bước cuối cùng, màn hình nền. Mỗi bài học đều có các lệnh để bạn thử. Hãy gõ đúng như được viết, rồi theo liên kết để đọc hướng dẫn đầy đủ.

Trong các ví dụ, những dòng bắt đầu bằng `#` là chú thích: bạn không cần gõ chúng. Bên trong Lepton, `help` liệt kê mọi lệnh và `man COMMAND` hiển thị trang hướng dẫn sử dụng của lệnh đó (các trang này cũng có [trên trang web](man.html)). Ngoài ra còn có một chuyến tham quan ngắn hơn mà bạn có thể đi ngay trong hệ điều hành: `lepton-tutorial` ([các bài học của nó](lepton-tutorial.html)).

## 1. Chạy Lepton

Lepton chạy trong một máy ảo trên máy Mac của bạn (nó được xây dựng cho Apple silicon và các máy ARM 64-bit khác).

1. Tải ISO về từ [trang chủ](../#download).
2. Trong [UTM](https://mac.getutm.app/), tạo một VM mới: **Virtualize → Linux**, chọn ISO làm ảnh khởi động và cấp cho nó từ 2 GB bộ nhớ trở lên (4 GB nếu dùng Firefox).
3. Khởi động VM. Sau vài giây, bạn sẽ thấy dấu nhắc lệnh, đã đăng nhập sẵn với tài khoản `root`.

```sh
neofetch            # hệ thống bạn đang chạy
uname -a
ls /
```

Đây là hệ thống **chạy trực tiếp** (live): nó chạy hoàn toàn trong bộ nhớ, nên mọi thứ bạn làm sẽ mất khi VM dừng. Bài học tiếp theo sẽ giữ lại hệ thống này.

Xem thêm: [Bắt đầu](getting-started.html).

## 2. Cài đặt lên ổ đĩa

1. Dừng VM và thêm một ổ đĩa: **Drives → New → VirtIO**, từ 4 GB trở lên.
2. Khởi động VM và chạy:

   ```sh
   lepton-install
   ```

   Xác nhận ổ đĩa, rồi tạo tài khoản của bạn: một tên người dùng và một mật khẩu. (Nếu ổ đĩa đã có hệ thống khác thì chúng vẫn được giữ nguyên: thay vào đó, Lepton đề xuất một phân vùng trống hoặc phần dung lượng còn trống.)
3. Chạy `poweroff`, tháo ISO ra (**CD/DVD → Clear**) rồi khởi động lại VM.
4. Đăng nhập bằng tên người dùng và mật khẩu của bạn.

Giờ ổ đĩa có hai phân vùng: `LEPTON-OS`, chính là Lepton, và `LEPTON-DATA`, chứa thư mục home, các ứng dụng và thiết lập của bạn. Một bản phát hành mới chỉ thay thế phân vùng đầu tiên (bài 17).

Xem thêm: [Cài đặt lên ổ đĩa](getting-started.html#install-to-a-disk).

## 3. Shell

Bạn đang ở trong `lsh`, shell của Lepton. Nó hoạt động giống zsh hay bash, với chỉnh sửa dòng lệnh, lịch sử, tự động hoàn thành và dấu nhắc starship.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # đường ống (pipe)
sleep 30 &                  # một tác vụ chạy nền
jobs
history | tail
```

Nhấn **Tab** để hoàn thành tên lệnh và tên tệp, **↑** để xem lịch sử, và **C-r** để tìm trong lịch sử (giống fzf: gõ một phần của lệnh, nhấn Enter để lấy lại lệnh đó). Các alias của bạn được lấy từ `~/.zshrc`.

Xem thêm: [Shell](shell.html).

## 4. Tệp và trình soạn thảo

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # trình soạn thảo
```

`le` là một trình soạn thảo kiểu Spacemacs: bạn bắt đầu ở chế độ normal. Nhấn `o` để mở một dòng mới bên dưới, gõ gì đó, nhấn **Esc**, rồi gõ `:wq` để lưu và thoát (hoặc **SPC f s** để lưu). `vi`, `vim` và `emacs` cũng mở trình soạn thảo này.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

Xem thêm: [Trình soạn thảo](editor.html).

## 5. Thêm về trình soạn thảo

`le` làm được những gì Vim làm, và cả một vài điều Spacemacs làm:

- **Macro**: `qa` bắt đầu ghi, `q` dừng ghi, `@a` phát lại (`100@a` tự dừng khi tới dòng cuối cùng). Macro được lưu lại: lần mở `le` tiếp theo vẫn còn chúng.
- **Khối trực quan** (visual block): `C-v` chọn theo cột; `I` hoặc `A` gõ trên mọi dòng cùng lúc; `d`, `y`, `p` cắt, sao chép và dán khối.
- **Thanh ghi**: `"ayy` sao chép vào thanh ghi a, `"ap` dán nội dung đó ra.
- **Dấu vị trí**: `ma` đánh dấu chỗ hiện tại, `'a` quay lại chỗ đó.
- **Thay thế khắp nơi**: `:%s/old/new/g` trong tệp; `SPC p R` trên toàn bộ dự án, hỏi ở từng chỗ khớp (`y`, `n`, `!` để thay tất cả); `SPC f S` lưu mọi tệp đã thay đổi.
- **Chuột và dán**: nhấp để di chuyển, kéo để chọn, lăn chuột để cuộn; Ctrl+Shift+V dán đúng y nguyên những gì bạn đã sao chép.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # rồi thử: gg C-v jj I# Esc
```

Xem thêm: [Soạn thảo trong le](editing.html).

## 6. tmux

`tmux` chia màn hình của bạn thành các cửa sổ (window) và ô (pane), dùng `~/.tmux.conf` của bạn. Phím tiền tố là **C-t**.

```sh
tmux
```

Sau đó hãy thử **C-t c** (một cửa sổ mới: nó sẽ hỏi tên), **C-t n** (cửa sổ kế tiếp), **C-t v** và **C-t s** (chia ô thành hai bên cạnh nhau, hoặc trên và dưới), và **C-t d** để tách ra (detach). `tmux attach` sẽ đưa nó trở lại.

Xem thêm: [tmux](tmux.html).

## 7. Mạng và Wi-Fi

Mạng của VM tự hoạt động, không cần thiết lập.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # trình duyệt web dạng văn bản
```

Khi một bộ chuyển đổi Wi-Fi USB được chuyển vào VM (menu **USB** của UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # hỏi mật khẩu mạng
wifi
```

Xem thêm: [Mạng](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub và SSH

```sh
ssh-keygen                      # khóa của bạn, ~/.ssh/id_ed25519
gh auth login                   # một token GitHub
gh ssh-key add                  # tải khóa của bạn lên
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` đăng nhập vào các máy của chính bạn bằng cùng khóa đó.

Xem thêm: [git và GitHub](git.html), [SSH](ssh.html).

## 9. Elixir và các gói

Các lệnh của Lepton được viết bằng Elixir, và bạn có thể tự viết lệnh của riêng mình.

```sh
iex                                           # Elixir tương tác (C-d hoặc exit để thoát)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

Xem thêm: [Elixir](elixir.html), [Các gói](packages.html).

## 10. Dịch vụ

`svc` giữ cho các chương trình chạy nền và khởi động chúng khi máy khởi động.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c để ngừng theo dõi
sudo svc stop clock
```

Xem thêm: [Dịch vụ](services.html).

## 11. Người dùng và sudo

Tài khoản của bạn chạy các lệnh quản trị bằng `sudo`, lệnh này sẽ hỏi mật khẩu của bạn.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # một tài khoản khác, được phép dùng sudo
sudo passwd sam
```

Xem thêm: [Người dùng và sudo](users.html).

## 12. Thiết bị USB, ổ đĩa và thẻ SD

Cắm thiết bị vào máy Mac và chuyển chúng vào VM từ menu **USB** của UTM. Hub, bàn phím và chuột hoạt động ngay khi chúng xuất hiện.

```sh
usb                         # các thiết bị USB, dưới dạng cây gồm hub và cổng
input                       # bàn phím, chuột, bảng vẽ
```

USB hoặc thẻ SD được gắn (mount) vào `/media` chỉ trong một hai giây, và có một biểu tượng trên màn hình nền (bài 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # rồi rút nó ra
```

Xem thêm: [Thiết bị USB](usb.html), [Ổ đĩa và thẻ SD](storage.html).

## 13. Thêm màn hình

Cấp cho VM một màn hình thứ hai (UTM: thêm một **Display** có card là `virtio-gpu-pci`, không phải `virtio-ramfb`; xem [màn hình](displays.html)). Màn hình nền sẽ trải rộng trên cả hai. Ở đó, trong một cửa sổ terminal, `photon display` liệt kê các màn hình, `photon display mirror` hiển thị cùng một hình ảnh trên cả hai và `photon display extend` gộp chúng lại thành một màn hình nền. **Alt+Shift+Right** chuyển một cửa sổ sang màn hình kế tiếp. Nếu mọi thứ trông quá to trên một màn hình, `photon display scale 75 2` sẽ thu nhỏ chúng trên màn hình 2, và `photon display scale 100 2` đưa chúng về như cũ.

Xem thêm: [Nhiều hơn một màn hình](displays.html).

## 14. Âm thanh

Cấp cho VM một thiết bị âm thanh (UTM: **Sound**), rồi:

```sh
sound test                  # ba nốt nhạc
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

Trên màn hình nền, các phím âm lượng đều hoạt động, và biểu tượng loa trên thanh tác vụ mở bảng điều chỉnh âm lượng.

Xem thêm: [Âm thanh](sound.html).

## 15. Bluetooth

Khi một bộ chuyển đổi Bluetooth USB được chuyển vào VM, hãy đưa bàn phím, chuột hoặc tai nghe vào chế độ ghép đôi, rồi:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # theo tên hoặc địa chỉ
bluetooth
```

Lần đầu tiên, lệnh này sẽ cài đặt hỗ trợ Bluetooth (khoảng 8 MB). Khi ghép đôi một bàn phím, một dãy số sẽ hiện ra: hãy gõ dãy số đó trên bàn phím Bluetooth và nhấn Enter. Tai nghe đã ghép đôi sẽ trở thành nơi phát âm thanh.

Trên màn hình nền, biểu tượng Bluetooth trên thanh tác vụ làm được những việc tương tự.

Xem thêm: [Bluetooth](bluetooth.html).

## 16. Dotfiles của bạn

Lepton đọc các tệp cấu hình thật của bạn: `~/.zshrc`, `~/.spacemacs`, `~/.tmux.conf`, dấu nhắc starship và `~/.gitconfig`.

```sh
keys                        # mọi phím tắt đã được nạp
keys tmux
```

Xem thêm: [Áp dụng dotfiles của bạn](dotfiles.html).

## 17. Nâng cấp lên bản phát hành mới

Khi có bản phát hành mới:

1. Tải ISO mới về và chọn nó cho ổ **CD/DVD** của VM.
2. Khởi động VM, đăng nhập và chạy `sudo lepton-install`. Lệnh này sẽ tìm Lepton của bạn và nâng cấp nó.
3. Chạy `sudo poweroff`, tháo ISO ra và khởi động VM.

Chỉ `LEPTON-OS` được thay thế: tệp, ứng dụng, tài khoản và thiết lập của bạn vẫn được giữ nguyên. Bạn cũng có thể nâng cấp từ bên trong Lepton bằng một ISO đã tải về: `sudo lepton-install --iso lepton.iso`, rồi `sudo reboot`.

Xem thêm: [Cập nhật Lepton](updating.html).

## 18. Firefox

Firefox chạy trên màn hình nền. Hãy cài đặt nó ngay bây giờ (khoảng 277 MB), để nó sẵn sàng khi bạn tới đó:

```sh
sudo app install firefox
```

Hãy cấp cho VM 4 GB bộ nhớ để chạy Firefox. Nó cũng phát được video và âm thanh.

Xem thêm: [Firefox](firefox.html), [các ứng dụng khác](apps.html).

## 19. Màn hình nền

Bước cuối cùng: màn hình nền đồ họa của Lepton, với thanh tác vụ, các biểu tượng và menu Start. Khi bạn đã vào đó:

- Nhấp đúp vào **Terminal** trên màn hình nền, hoặc nhấn **Alt+Return**. Mọi lệnh trong chuyến tham quan này đều chạy được trong các cửa sổ của nó.
- Nhấp đúp vào **Firefox**, hoặc chạy `firefox https://trylepton.app` trong một cửa sổ terminal.
- Kéo cửa sổ bằng thanh tiêu đề; **Alt+Tab** chuyển qua lại giữa các cửa sổ.
- **Start** (hoặc **C-Esc**) chứa các ứng dụng. Bên cạnh đồng hồ, thanh tác vụ có âm lượng, cùng Wi-Fi và Bluetooth khi có phần cứng tương ứng.
- **Print** lưu ảnh chụp màn hình vào `~/Pictures` (**Super+Shift+3** trên bàn phím Mac), lệnh `screenshot` trong cửa sổ terminal cũng vậy.
- **Exit Desktop** trong menu Start đưa bạn về console (**C-Alt-Backspace** cũng vậy); tại đó, `sudo poweroff` sẽ tắt Lepton.

Trang [Màn hình nền](desktop.html) có hướng dẫn đầy đủ, cùng giao diện đơn giản hơn, `photon`. Giờ hãy khởi động màn hình nền, từ cửa sổ của VM (không phải từ một phiên SSH):

```sh
classic
```

## Tiếp theo

- [Lệnh](commands.html): mọi lệnh và các tùy chọn của chúng.
- [Phím tắt](keybindings.html): của trình soạn thảo, của tmux và của shell.
- [Hạn chế](limitations.html): những gì Lepton chưa làm được.
