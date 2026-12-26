---
title: الدليل التعليمي
summary: جولة إرشادية في Lepton، من الإقلاع الأول إلى الصدفة والمحرر وأجهزة USB والصوت وBluetooth والترقيات وFirefox، وأخيرًا سطح المكتب.
lang: ar
name: العربية
toc: في هذه الصفحة
---

# الدليل التعليمي

تأخذك هذه الجولة في Lepton خطوة بخطوة، من تنزيله إلى محركات USB والصوت
وBluetooth والترقية إلى إصدار جديد وFirefox، ثم سطح المكتب في الخطوة
الأخيرة. في كل درس أوامر للتجربة: تُكتب كما هي، ثم يقود الرابط إلى الدليل
الكامل.

الأسطر التي تبدأ بـ `#` في الأمثلة تعليقات لا تُكتب. داخل Lepton، يسرد
`help` جميع الأوامر، ويعرض `man COMMAND` صفحة الدليل الخاصة بالأمر (وهي
متاحة [على الموقع](man.html) أيضًا). وهناك أيضًا جولة أقصر داخل نظام التشغيل
نفسه: `lepton-tutorial` ([دروسها](lepton-tutorial.html)).

## 1. تشغيل Lepton

يعمل Lepton في آلة افتراضية على جهاز Mac (فهو مصمَّم لمعالجات Apple
silicon وغيرها من أجهزة ARM ذات 64 بت).

1. تنزيل ملف ISO من [الصفحة الرئيسية](../#download).
2. إنشاء آلة افتراضية جديدة في [UTM](https://mac.getutm.app/): **Virtualize →
   Linux**، واختيار ملف ISO صورةً للإقلاع، وتخصيص 2 GB من الذاكرة أو أكثر
   (4 GB لـ Firefox).
3. تشغيلها. بعد بضع ثوانٍ يظهر موجّه الأوامر، والجلسة مسجَّلة باسم `root`.

```sh
neofetch            # النظام الذي يعمل الآن
uname -a
ls /
```

هذا هو النظام **الحي**: يعمل بالكامل في الذاكرة، لذا يضيع كل ما يُفعل فيه
عند إيقافه. والدرس التالي يحفظه.

المزيد: [البدء](getting-started.html).

## 2. التثبيت على قرص

1. إيقاف الآلة الافتراضية وإضافة قرص: **Drives → New → VirtIO**، بسعة 4 GB أو أكثر.
2. تشغيل الآلة الافتراضية وتنفيذ:

   ```sh
   lepton-install
   ```

   بعد تأكيد القرص، يُنشأ الحساب: اسم مستخدم وكلمة مرور. (القرص الذي يحمل
   أنظمة أخرى يحتفظ بها: إذ يعرض Lepton بدلًا من ذلك قسمًا فارغًا أو مساحة
   حرة.)
3. `poweroff`، ثم إخراج ملف ISO (**CD/DVD → Clear**) وتشغيل الآلة الافتراضية من جديد.
4. تسجيل الدخول باسم المستخدم وكلمة المرور.

يضم القرص الآن قسمين: `LEPTON-OS`، وهو Lepton نفسه، و`LEPTON-DATA`، الذي
يحفظ المجلد الرئيسي والتطبيقات والإعدادات. والإصدار الجديد لا يستبدل إلا
الأول (الدرس 17).

المزيد: [التثبيت على قرص](getting-started.html#install-to-a-disk).

## 3. الصدفة

هذه هي `lsh`، صدفة Lepton. تعمل مثل zsh أو bash، مع تحرير السطر وسجل
الأوامر والإكمال التلقائي وموجّه starship.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # الأنابيب
sleep 30 &                  # مهمة في الخلفية
jobs
history | tail
```

يُكمل **Tab** الأوامر وأسماء الملفات، ويعرض **↑** السجل، ويبحث فيه **C-r**
(على طريقة fzf: تُكتب أجزاء من الأمر، ثم يعيده Enter). وتأتي الأسماء
المستعارة (aliases) من ملف `~/.zshrc`.

المزيد: [الصدفة](shell.html).

## 4. الملفات والمحرر

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # المحرر
```

`le` محرر على طراز Spacemacs، يبدأ في الوضع العادي (normal). يفتح `o`
سطرًا جديدًا تحت السطر الحالي؛ وبعد كتابة شيء ما، يُضغط **Esc**، ثم `:wq`
للحفظ والخروج (أو **SPC f s** للحفظ فقط). والأوامر `vi` و`vim` و`emacs`
تشغّله أيضًا.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

المزيد: [المحرر](editor.html).

## 5. المزيد من المحرر

يفعل `le` ما يفعله Vim، وبعض ما يفعله Spacemacs:

- **وحدات الماكرو**: `qa` يبدأ التسجيل، و`q` يوقفه، و`@a` يشغّله (`100@a`
  يتوقف عند السطر الأخير من تلقاء نفسه). وهي محفوظة: يجدها `le` التالي أيضًا.
- **التحديد العمودي**: `C-v` يحدد أعمدة؛ و`I` أو `A` يكتبان في كل الأسطر
  دفعة واحدة، و`d` و`y` و`p` تقص الكتل وتنسخها وتلصقها.
- **المسجّلات**: `"ayy` ينسخ إلى المسجّل a، و`"ap` يلصق محتواه.
- **العلامات**: `ma` يضع علامة على الموضع، و`'a` يعود إليه.
- **الاستبدال في كل مكان**: `:%s/old/new/g` داخل الملف؛ و`SPC p R` في
  المشروع كله، مع السؤال عند كل تطابق (`y` أو `n` أو `!` للكل)؛ و`SPC f S`
  يحفظ كل الملفات المعدَّلة.
- **الفأرة واللصق**: النقر لتحريك المؤشر، والسحب للتحديد، والعجلة للتمرير؛
  وCtrl+Shift+V يلصق ما نُسخ كما هو تمامًا.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # وبعدها للتجربة: gg C-v jj I# Esc
```

المزيد: [التحرير في le](editing.html).

## 6. tmux

يقسم `tmux` الشاشة إلى نوافذ وأجزاء (panes)، وفق إعدادات
`~/.tmux.conf`. والبادئة هي **C-t**.

```sh
tmux
```

بعد ذلك يمكن تجربة **C-t c** (نافذة جديدة: يُطلب اسم لها)، و**C-t n**
(النافذة التالية)، و**C-t v** و**C-t s** (تقسيم الجزء جنبًا إلى جنب، أو
أعلى وأسفل)، و**C-t d** للفصل (detach). ويعيدها `tmux attach`.

المزيد: [tmux](tmux.html).

## 7. الشبكة وWi-Fi

تعمل شبكة الآلة الافتراضية من تلقاء نفسها.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # متصفح ويب نصي
```

مع محوّل Wi-Fi عبر USB ممرَّر إلى الآلة الافتراضية (من قائمة **USB** في UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # يطلب عبارة المرور
wifi
```

المزيد: [الشبكات](networking.html)، [Wi-Fi](wifi.html).

## 8. git وGitHub وSSH

```sh
ssh-keygen                      # المفتاح، ~/.ssh/id_ed25519
gh auth login                   # رمز وصول (token) لـ GitHub
gh ssh-key add                  # رفع المفتاح
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

ويسجّل `ssh you@server` الدخول إلى أجهزتك الخاصة بالمفتاح نفسه.

المزيد: [git وGitHub](git.html)، [SSH](ssh.html).

## 9. Elixir والحزم

أوامر Lepton مكتوبة بلغة Elixir، ويمكنك كتابة أوامرك الخاصة.

```sh
iex                                           # Elixir تفاعليًا (C-d أو exit للخروج)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

المزيد: [Elixir](elixir.html)، [الحزم](packages.html).

## 10. الخدمات

يُبقي `svc` البرامج قيد التشغيل في الخلفية، ويشغّلها عند الإقلاع.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c لإيقاف المتابعة
sudo svc stop clock
```

المزيد: [الخدمات](services.html).

## 11. المستخدمون وsudo

ينفّذ حسابك الأوامر الإدارية باستخدام `sudo`، الذي يطلب كلمة المرور.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # حساب آخر، يُسمح له باستخدام sudo
sudo passwd sam
```

المزيد: [المستخدمون وsudo](users.html).

## 12. أجهزة USB والمحركات وبطاقات SD

تُوصَل الأجهزة بجهاز Mac وتُمرَّر إلى الآلة الافتراضية من قائمة **USB** في
UTM. وتعمل الموزّعات (hubs) ولوحات المفاتيح والفئران فور ظهورها.

```sh
usb                         # أجهزة USB، على شكل شجرة من الموزّعات والمنافذ
input                       # لوحات المفاتيح والفئران والألواح الرسومية
```

تُركَّب ذاكرة USB أو بطاقة SD تحت `/media` خلال ثانية أو ثانيتين، وتظهر لها
أيقونة على سطح المكتب (الدرس 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # ثم يمكن نزعها
```

المزيد: [أجهزة USB](usb.html)، [المحركات وبطاقات SD](storage.html).

## 13. شاشات إضافية

يمكن إعطاء الآلة الافتراضية شاشة ثانية (في UTM: إضافة **Display** بطاقته
`virtio-gpu-pci`، وليس `virtio-ramfb`؛ والتفاصيل في
[الشاشات](displays.html)). يمتد سطح المكتب على الشاشتين. وهناك، في نافذة
طرفية، يسرد `photon display` الشاشات، ويعرض `photon display
mirror` الصورة نفسها على الاثنتين، ويجعلهما `photon display extend` سطح
مكتب واحدًا من جديد. وينقل **Alt+Shift+Right** النافذة إلى الشاشة التالية.
وإذا بدت العناصر كبيرة جدًا على إحداهما، فإن `photon display scale 75 2`
يصغّرها على الشاشة 2، ويعيدها `photon display scale 100 2` كما كانت.

المزيد: [أكثر من شاشة](displays.html).

## 14. الصوت

بعد إعطاء الآلة الافتراضية جهاز صوت (في UTM: **Sound**):

```sh
sound test                  # ثلاث نغمات
volume                      # يعرض مثلًا: Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

على سطح المكتب، تعمل مفاتيح الصوت، ويفتح رمز مكبّر الصوت في شريط المهام
أداة التحكم في مستوى الصوت.

المزيد: [الصوت](sound.html).

## 15. Bluetooth

مع محوّل Bluetooth عبر USB ممرَّر إلى الآلة الافتراضية، تُوضع لوحة مفاتيح أو
فأرة أو سماعات رأس في وضع الإقران، ثم:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # بالاسم أو بالعنوان
bluetooth
```

في المرة الأولى، يثبّت هذا دعم Bluetooth (نحو 8 MB). وعند إقران لوحة
مفاتيح يظهر رقم: يُكتب على لوحة مفاتيح Bluetooth ثم يُضغط Enter. وتصبح
السماعات المقترنة هي مخرج الصوت.

على سطح المكتب، يؤدي رمز Bluetooth في شريط المهام الوظائف نفسها.

المزيد: [Bluetooth](bluetooth.html).

## 16. ملفات الإعداد (dotfiles)

يقرأ Lepton ملفات الإعداد الحقيقية: `~/.zshrc` و`~/.spacemacs`
و`~/.tmux.conf` وموجّه starship و`~/.gitconfig`.

```sh
keys                        # كل اختصارات المفاتيح التي حُمّلت
keys tmux
```

المزيد: [ملفات الإعداد، مطبَّقةً](dotfiles.html).

## 17. الترقية إلى إصدار جديد

عند صدور إصدار جديد:

1. تنزيل ملف ISO الجديد واختياره لمحرك **CD/DVD** في الآلة الافتراضية.
2. تشغيل الآلة الافتراضية وتسجيل الدخول وتنفيذ `sudo lepton-install`.
   فيعثر على Lepton المثبَّت ويرقّيه.
3. `sudo poweroff`، ثم إخراج ملف ISO وتشغيل الآلة الافتراضية.

لا يُستبدل إلا `LEPTON-OS`: تبقى الملفات والتطبيقات والحسابات والإعدادات
كما هي. ويمكن أيضًا الترقية من داخل Lepton باستخدام ملف ISO منزَّل:
`sudo lepton-install --iso lepton.iso`، ثم `sudo reboot`.

المزيد: [تحديث Lepton](updating.html).

## 18. Firefox

يعمل Firefox على سطح المكتب. ويمكن تثبيته الآن (نحو 277 MB)، ليكون جاهزًا
عند الوصول إلى هناك:

```sh
sudo app install firefox
```

ويحتاج إلى 4 GB من ذاكرة الآلة الافتراضية. كما أنه يشغّل الفيديو والصوت.

المزيد: [Firefox](firefox.html)، [تطبيقات أخرى](apps.html).

## 19. سطح المكتب

الخطوة الأخيرة: سطح المكتب الرسومي في Lepton، مع شريط مهام وأيقونات وقائمة
Start. وعند الوصول إليه:

- نقر مزدوج على **Terminal** على سطح المكتب، أو الضغط على **Alt+Return**.
  وكل أوامر هذه الجولة تعمل في نوافذه.
- نقر مزدوج على **Firefox**، أو تنفيذ `firefox https://trylepton.app` في
  نافذة طرفية.
- تُسحب النوافذ من أشرطة عناوينها؛ ويبدّل **Alt+Tab** بينها.
- في **Start** (أو **C-Esc**) التطبيقات. وفي شريط المهام، بجانب الساعة،
  التحكم في مستوى الصوت، وكذلك Wi-Fi وBluetooth عند وجود العتاد اللازم لهما.
- يحفظ **Print** لقطة شاشة في `~/Pictures` (**Super+Shift+3** على لوحة
  مفاتيح Mac)، وكذلك يفعل `screenshot` في نافذة طرفية.
- يعيد **Exit Desktop** في قائمة Start إلى الطرفية النصية (وكذلك
  **C-Alt-Backspace**)؛ وهناك يُطفئ `sudo poweroff` نظام Lepton.

في صفحة [سطح المكتب](desktop.html) الدليل الكامل، وفيها أيضًا المظهر الأبسط،
`photon`. والآن يمكن تشغيل سطح المكتب، من نافذة الآلة الافتراضية (لا من
جلسة SSH):

```sh
classic
```

## الخطوات التالية

- [الأوامر](commands.html): كل أمر وخياراته.
- [اختصارات المفاتيح](keybindings.html): اختصارات المحرر وtmux والصدفة.
- [القيود](limitations.html): ما لا يفعله Lepton بعد.
