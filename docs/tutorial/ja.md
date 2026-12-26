---
title: チュートリアル
summary: Lepton をひととおり案内するツアーです。初めての起動から、シェル、エディタ、USB デバイス、サウンド、Bluetooth、アップグレード、Firefox、そして最後にデスクトップまでを扱います。
lang: ja
name: 日本語
toc: このページの内容
---

# チュートリアル

このツアーでは、Lepton を一歩ずつ紹介します。ダウンロードから始めて、USB ドライブ、サウンド、Bluetooth、新しいリリースへのアップグレード、Firefox と進み、最後のステップはデスクトップです。各レッスンには試せるコマンドがあります。そのとおりに入力してから、リンク先の詳しいガイドをご覧ください。

例の中で `#` から始まる部分はコメントなので、入力する必要はありません。Lepton では、`help` ですべてのコマンドの一覧が、`man COMMAND` でそのコマンドのマニュアルページが表示されます（[サイト上](man.html)にもあります）。OS の中で体験できる、もっと短いツアーもあります：`lepton-tutorial`（[レッスン一覧](lepton-tutorial.html)）。

## 1. Lepton を動かす

Lepton は Mac 上の仮想マシンで動作します（Apple シリコンやその他の 64 ビット ARM マシン向けに作られています）。

1. [ホームページ](../#download)から ISO をダウンロードします。
2. [UTM](https://mac.getutm.app/) で新しい仮想マシンを作成します。**Virtualize → Linux** を選び、ブートイメージとして ISO を指定し、メモリを 2 GB 以上（Firefox を使うなら 4 GB）割り当てます。
3. 仮想マシンを起動します。数秒後にプロンプトが表示され、`root` としてログインした状態になります。

```sh
neofetch            # 実行中のシステムを確認
uname -a
ls /
```

これは**ライブ**システムです。すべてメモリ上で動作するため、停止すると行った操作はすべて消えてしまいます。次のレッスンで、これを残せるようにします。

詳しくは：[はじめに](getting-started.html)。

## 2. ディスクにインストールする

1. 仮想マシンを停止し、ディスクを追加します：**Drives → New → VirtIO**、4 GB 以上。
2. 仮想マシンを起動して、次を実行します：

   ```sh
   lepton-install
   ```

   ディスクを確認したら、アカウント（ユーザー名とパスワード）を作成します。（ほかのシステムが入っているディスクでは、それらはそのまま残ります。Lepton は代わりに空のパーティションか空き領域を使うよう提案します。）
3. `poweroff` を実行し、ISO を取り出して（**CD/DVD → Clear**）、仮想マシンをもう一度起動します。
4. ユーザー名とパスワードでログインします。

これでディスクには 2 つのパーティションができました。`LEPTON-OS` は Lepton 本体、`LEPTON-DATA` にはホームディレクトリ、アプリ、設定が入ります。新しいリリースで置き換えられるのは前者だけです（レッスン 17）。

詳しくは：[ディスクへのインストール](getting-started.html#install-to-a-disk)。

## 3. シェル

いま使っているのは Lepton のシェル `lsh` です。zsh や bash と同じように使え、行編集、履歴、補完、starship のプロンプトを備えています。

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # パイプ
sleep 30 &                  # バックグラウンドジョブ
jobs
history | tail
```

**Tab** でコマンドやファイル名を補完し、**↑** で履歴をたどり、**C-r** で履歴を検索できます（fzf と同じように、コマンドの一部を入力して Enter を押すとそのコマンドが呼び出されます）。エイリアスは `~/.zshrc` から読み込まれます。

詳しくは：[シェル](shell.html)。

## 4. ファイルとエディタ

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # エディタ
```

`le` は Spacemacs 風のエディタで、起動時はノーマルモードです。`o` を押して下に新しい行を開き、何か入力して **Esc** を押し、`:wq` で保存して終了します（保存だけなら **SPC f s**）。`vi`、`vim`、`emacs` でも起動します。

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

詳しくは：[エディタ](editor.html)。

## 5. エディタをもっと使う

`le` は Vim でできることに加え、Spacemacs の機能もいくつか使えます：

- **マクロ**：`qa` で記録を始め、`q` で止め、`@a` で再生します（`100@a` は最終行で自動的に止まります）。マクロは保存されるので、次に `le` を開いたときにも使えます。
- **矩形選択**：`C-v` で列を選択します。`I` や `A` ですべての行に一度に入力でき、`d`、`y`、`p` でブロックを切り取り・貼り付けできます。
- **レジスタ**：`"ayy` でレジスタ a にコピーし、`"ap` で貼り付けます。
- **マーク**：`ma` で現在位置にマークを付け、`'a` でそこへ戻ります。
- **一括置換**：`:%s/old/new/g` でファイル内を置換します。`SPC p R` ではプロジェクト全体を対象に、一致するたびに確認しながら置換します（`y`、`n`、すべてなら `!`）。`SPC f S` で変更したファイルをすべて保存します。
- **マウスと貼り付け**：クリックでカーソル移動、ドラッグで選択、ホイールでスクロールできます。Ctrl+Shift+V はコピーした内容をそのまま貼り付けます。

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # 続けて試してみましょう：gg C-v jj I# Esc
```

詳しくは：[le での編集](editing.html)。

## 6. tmux

`tmux` は `~/.tmux.conf` を読み込み、画面をウィンドウとペインに分割します。プレフィックスキーは **C-t** です。

```sh
tmux
```

続けて、**C-t c**（新しいウィンドウ。名前を尋ねられます）、**C-t n**（次のウィンドウ）、**C-t v** と **C-t s**（ペインを左右または上下に分割）、そしてデタッチする **C-t d** を試してみましょう。`tmux attach` で元に戻れます。

詳しくは：[tmux](tmux.html)。

## 7. ネットワークと Wi-Fi

仮想マシンのネットワークは、設定しなくてもそのまま使えます。

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # テキストベースのウェブブラウザ
```

USB Wi-Fi アダプタを仮想マシンに渡した場合（UTM の **USB** メニュー）：

```sh
wifi scan
sudo wifi connect MyNetwork     # パスフレーズを尋ねられます
wifi
```

詳しくは：[ネットワーク](networking.html)、[Wi-Fi](wifi.html)。

## 8. git、GitHub、SSH

```sh
ssh-keygen                      # 鍵を作成：~/.ssh/id_ed25519
gh auth login                   # GitHub のトークン
gh ssh-key add                  # 鍵をアップロード
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` を使えば、同じ鍵で自分のマシンにログインできます。

詳しくは：[git と GitHub](git.html)、[SSH](ssh.html)。

## 9. Elixir とパッケージ

Lepton のコマンドは Elixir で書かれていて、自分でコマンドを書くこともできます。

```sh
iex                                           # 対話型の Elixir（C-d か exit で終了）
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

詳しくは：[Elixir](elixir.html)、[パッケージ](packages.html)。

## 10. サービス

`svc` はプログラムをバックグラウンドで動かし続け、起動時に自動で開始します。

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c で追跡を終了
sudo svc stop clock
```

詳しくは：[サービス](services.html)。

## 11. ユーザーと sudo

管理用のコマンドは `sudo` を付けて実行します。その際にパスワードを尋ねられます。

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # sudo を使える別のアカウント
sudo passwd sam
```

詳しくは：[ユーザーと sudo](users.html)。

## 12. USB デバイス、ドライブ、SD カード

デバイスを Mac に接続し、UTM の **USB** メニューから仮想マシンに渡します。ハブ、キーボード、マウスは認識されるとすぐに使えます。

```sh
usb                         # USB デバイスをハブとポートのツリーで表示
input                       # キーボード、マウス、タブレット
```

USB メモリや SD カードは 1〜2 秒で `/media` の下にマウントされ、デスクトップにアイコンが表示されます（レッスン 19）：

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # それから取り外す
```

詳しくは：[USB デバイス](usb.html)、[ドライブと SD カード](storage.html)。

## 13. ディスプレイを増やす

仮想マシンに 2 台目のディスプレイを追加します（UTM で **Display** を追加し、カードには `virtio-ramfb` ではなく `virtio-gpu-pci` を選びます。[ディスプレイ](displays.html)を参照）。デスクトップは両方のディスプレイにまたがって表示されます。デスクトップのターミナルウィンドウで、`photon display` を実行するとディスプレイの一覧が、`photon display mirror` を実行すると両方に同じ画面が表示され、`photon display extend` を実行すると再び 1 つのデスクトップになります。**Alt+Shift+Right** でウィンドウを次のディスプレイへ移動できます。どちらかのディスプレイで表示が大きすぎる場合は、`photon display scale 75 2` でディスプレイ 2 の表示を小さくでき、`photon display scale 100 2` で元に戻せます。

詳しくは：[複数のディスプレイ](displays.html)。

## 14. サウンド

仮想マシンにサウンドデバイスを追加してから（UTM：**Sound**）、次を実行します：

```sh
sound test                  # 3 つの音を鳴らす
volume                      # Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

デスクトップでは音量キーが使え、タスクバーのスピーカーをクリックすると音量調整が開きます。

詳しくは：[サウンド](sound.html)。

## 15. Bluetooth

USB Bluetooth アダプタを仮想マシンに渡したら、キーボード、マウス、ヘッドホンなどをペアリングモードにして、次を実行します：

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # 名前またはアドレスで指定
bluetooth
```

初回は Bluetooth のサポート（約 8 MB）がインストールされます。キーボードをペアリングすると番号が表示されるので、その Bluetooth キーボードで番号を入力して Enter を押してください。ペアリングしたヘッドホンが音の出力先になります。

デスクトップでは、タスクバーの Bluetooth アイコンから同じ操作ができます。

詳しくは：[Bluetooth](bluetooth.html)。

## 16. dotfiles

Lepton は本物の設定ファイルを読み込みます。`~/.zshrc`、`~/.spacemacs`、`~/.tmux.conf`、starship のプロンプト、`~/.gitconfig` です。

```sh
keys                        # 読み込まれたすべてのキーバインド
keys tmux
```

詳しくは：[dotfiles の適用](dotfiles.html)。

## 17. 新しいリリースへのアップグレード

新しいリリースが出たら：

1. 新しい ISO をダウンロードし、仮想マシンの **CD/DVD** ドライブに指定します。
2. 仮想マシンを起動してログインし、`sudo lepton-install` を実行します。インストール済みの Lepton が見つかり、アップグレードされます。
3. `sudo poweroff` を実行し、ISO を取り出してから仮想マシンを起動します。

置き換えられるのは `LEPTON-OS` だけで、ファイル、アプリ、アカウント、設定はそのまま残ります。ダウンロードした ISO を使って Lepton の中からアップグレードすることもできます：`sudo lepton-install --iso lepton.iso` を実行してから `sudo reboot` します。

詳しくは：[Lepton のアップデート](updating.html)。

## 18. Firefox

Firefox はデスクトップで動作します。デスクトップに着いたらすぐ使えるよう、今のうちにインストールしておきましょう（約 277 MB）：

```sh
sudo app install firefox
```

そのために仮想マシンには 4 GB のメモリを割り当ててください。動画や音声も再生できます。

詳しくは：[Firefox](firefox.html)、[その他のアプリ](apps.html)。

## 19. デスクトップ

最後のステップは、タスクバー、アイコン、Start メニューを備えた Lepton のグラフィカルなデスクトップです。デスクトップに入ったら：

- デスクトップの **Terminal** をダブルクリックするか、**Alt+Return** を押します。このツアーのコマンドはすべて、そのウィンドウで使えます。
- **Firefox** をダブルクリックするか、ターミナルウィンドウで `firefox https://trylepton.app` を実行します。
- ウィンドウはタイトルバーをドラッグして動かします。**Alt+Tab** でウィンドウを切り替えます。
- **Start**（または **C-Esc**）にアプリがあります。タスクバーの時計の横には音量があり、対応するハードウェアがあれば Wi-Fi と Bluetooth も表示されます。
- **Print** でスクリーンショットが `~/Pictures` に保存されます（Mac のキーボードでは **Super+Shift+3**）。ターミナルウィンドウで `screenshot` を実行しても同じです。
- Start メニューの **Exit Desktop** でコンソールに戻ります（**C-Alt-Backspace** でも戻れます）。そこで `sudo poweroff` を実行すると Lepton の電源が切れます。

詳しいガイドと、よりシンプルな外観の `photon` については[デスクトップ](desktop.html)をご覧ください。それでは、仮想マシンのウィンドウから（SSH セッションからではなく）デスクトップを起動しましょう：

```sh
classic
```

## 次に読むもの

- [コマンド](commands.html)：すべてのコマンドとそのオプション。
- [キーバインド](keybindings.html)：エディタ、tmux、シェルのキーバインド。
- [制限事項](limitations.html)：Lepton がまだできないこと。
