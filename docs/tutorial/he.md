---
title: מדריך
summary: סיור מודרך ב-Lepton, מהאתחול הראשון ועד המעטפת, העורך, התקני USB, שמע, Bluetooth, שדרוגים, Firefox ולבסוף שולחן העבודה.
lang: he
name: עברית
toc: בעמוד זה
---

# מדריך

הסיור הזה מוביל אתכם ב-Lepton צעד אחר צעד: מההורדה, דרך כונני USB, שמע,
Bluetooth, שדרוג לגרסה חדשה ו-Firefox, ועד שולחן העבודה כשלב האחרון. בכל
שיעור יש פקודות לנסות. הקלידו אותן בדיוק כפי שהן, ואז עברו בקישור למדריך המלא.

שורות שמתחילות ב-`#` בדוגמאות הן הערות: אין צורך להקליד אותן. בתוך Lepton,
הפקודה `help` מציגה את כל הפקודות, ו-`man COMMAND` מציגה את דף העזרה של
הפקודה (הם זמינים גם [באתר](man.html)). יש גם סיור קצר יותר שאפשר לעבור בתוך
מערכת ההפעלה עצמה: `lepton-tutorial` ([השיעורים שלו](lepton-tutorial.html)).

## 1. הפעלת Lepton

Lepton רצה במכונה וירטואלית על ה-Mac שלכם (היא בנויה עבור Apple silicon
ומחשבי ARM אחרים של 64 ביט).

1. הורידו את קובץ ה-ISO מ[דף הבית](../#download).
2. ב-[UTM](https://mac.getutm.app/), צרו מכונה וירטואלית חדשה: **Virtualize →
   Linux**, בחרו את ה-ISO כתמונת האתחול, והקצו לה 2 GB זיכרון או יותר
   (4 GB עבור Firefox).
3. הפעילו אותה. אחרי כמה שניות תופיע שורת הפקודה, כשאתם מחוברים כ-`root`.

```sh
neofetch            # מה רץ כאן
uname -a
ls /
```

זו המערכת **החיה**: היא רצה כולה בזיכרון, ולכן כל מה שתעשו בה נעלם כשהיא
נעצרת. השיעור הבא שומר אותה.

עוד: [תחילת העבודה](getting-started.html).

## 2. התקנה על דיסק

1. עצרו את המכונה הווירטואלית והוסיפו דיסק: **Drives → New → VirtIO**, בגודל 4 GB או יותר.
2. הפעילו את המכונה הווירטואלית והריצו:

   ```sh
   lepton-install
   ```

   אשרו את הדיסק, ואז צרו את החשבון שלכם: שם משתמש וסיסמה. (דיסק שיש עליו
   מערכות אחרות שומר עליהן: Lepton מציעה במקום זאת מחיצה ריקה או שטח פנוי.)
3. `poweroff`, הוציאו את ה-ISO (**CD/DVD → Clear**) והפעילו שוב את המכונה הווירטואלית.
4. התחברו עם שם המשתמש והסיסמה שלכם.

בדיסק יש עכשיו שתי מחיצות: `LEPTON-OS`, שהיא Lepton עצמה, ו-`LEPTON-DATA`,
שמכילה את תיקיית הבית, האפליקציות וההגדרות שלכם. גרסה חדשה מחליפה רק את
הראשונה (שיעור 17).

עוד: [התקנה על דיסק](getting-started.html#install-to-a-disk).

## 3. המעטפת

אתם ב-`lsh`, המעטפת של Lepton. היא עובדת כמו zsh או bash, עם עריכת שורה,
היסטוריה, השלמה אוטומטית ושורת פקודה של starship.

```sh
echo "Hello from $USER"
for i in 1 2 3; do echo "round $i"; done
ls -la | grep conf          # צינורות
sleep 30 &                  # משימת רקע
jobs
history | tail
```

הקישו **Tab** כדי להשלים פקודות ושמות קבצים, **↑** להיסטוריה, ו-**C-r** כדי
לחפש בה (כמו ב-fzf: הקלידו חלקים מפקודה, ו-Enter מחזיר אותה). הכינויים
(aliases) שלכם מגיעים מ-`~/.zshrc`.

עוד: [המעטפת](shell.html).

## 4. קבצים והעורך

```sh
mkdir -p ~/notes && cd ~/notes
echo "first line" > todo.txt
cat todo.txt
le todo.txt                 # העורך
```

`le` הוא עורך בסגנון Spacemacs: מתחילים במצב רגיל (normal). הקישו `o` כדי
לפתוח שורה חדשה מתחת, הקלידו משהו, הקישו **Esc**, ואז `:wq` כדי לשמור ולצאת
(או **SPC f s** כדי לשמור). גם `vi`, `vim` ו-`emacs` מפעילים אותו.

```sh
grep -n line todo.txt
wc -l todo.txt
cp todo.txt done.txt && ls
```

עוד: [העורך](editor.html).

## 5. עוד על העורך

`le` עושה את מה ש-Vim עושה, ועוד כמה דברים ש-Spacemacs עושה:

- **מאקרו**: `qa` מתחיל להקליט, `q` עוצר, `@a` מריץ (`100@a` נעצר מעצמו
  בשורה האחרונה). המאקרו נשמרים: גם ב-`le` הבא הם יהיו זמינים.
- **בחירת בלוק**: `C-v` בוחר עמודות; `I` או `A` מקלידים בכל השורות בבת אחת,
  ו-`d`, `y`, `p` גוזרים, מעתיקים ומדביקים בלוקים.
- **רגיסטרים**: `"ayy` מעתיק לרגיסטר a, ו-`"ap` מדביק ממנו.
- **סימניות**: `ma` מסמן את המקום, ו-`'a` חוזר אליו.
- **החלפה בכל מקום**: `:%s/old/new/g` בקובץ; `SPC p R` בכל הפרויקט, עם שאלה
  בכל התאמה (`y`, `n`, `!` לכולן); `SPC f S` שומר כל קובץ ששונה.
- **עכבר והדבקה**: לחיצה מזיזה את הסמן, גרירה בוחרת, והגלגלת גוללת;
  Ctrl+Shift+V מדביק בדיוק את מה שהעתקתם.

```sh
printf 'apple one\nbanana two\ncherry three\n' > ~/fruit.txt
le ~/fruit.txt              # ואז נסו: gg C-v jj I# Esc
```

עוד: [עריכה ב-le](editing.html).

## 6. tmux

`tmux` מחלק את המסך לחלונות ולחלוניות, לפי ההגדרות ב-`~/.tmux.conf` שלכם.
התחילית (prefix) היא **C-t**.

```sh
tmux
```

אחר כך נסו **C-t c** (חלון חדש: הוא מבקש שם), **C-t n** (החלון הבא),
**C-t v** ו-**C-t s** (פיצול החלונית זו לצד זו, או למעלה ולמטה), ו-**C-t d**
כדי להתנתק (detach). `tmux attach` מחזיר אותו.

עוד: [tmux](tmux.html).

## 7. הרשת ו-Wi-Fi

הרשת של המכונה הווירטואלית עובדת מעצמה.

```sh
ip addr
ping -c 3 example.com
curl -s https://example.com | head
www example.com             # דפדפן אינטרנט טקסטואלי
```

עם מתאם Wi-Fi ב-USB שמועבר למכונה הווירטואלית (תפריט **USB** של UTM):

```sh
wifi scan
sudo wifi connect MyNetwork     # מבקש את סיסמת הרשת
wifi
```

עוד: [רשתות](networking.html), [Wi-Fi](wifi.html).

## 8. git, GitHub ו-SSH

```sh
ssh-keygen                      # המפתח שלכם, ~/.ssh/id_ed25519
gh auth login                   # אסימון (token) של GitHub
gh ssh-key add                  # העלאת המפתח שלכם
git clone git@github.com:you/your-repo.git
cd your-repo
echo "hi" >> README.md
git add README.md && git commit -m "Hello from Lepton" && git push
```

`ssh you@server` מתחבר למחשבים שלכם עם אותו מפתח.

עוד: [git ו-GitHub](git.html), [SSH](ssh.html).

## 9. Elixir וחבילות

הפקודות של Lepton כתובות ב-Elixir, ואפשר לכתוב גם פקודות משלכם.

```sh
iex                                           # Elixir אינטראקטיבי (C-d או exit ליציאה)
elixir -e 'IO.puts Enum.sum(1..100)'
lpm search json
sudo lpm install jason
elixir -e 'IO.puts Jason.encode!(%{hello: "lepton"})'
```

עוד: [Elixir](elixir.html), [חבילות](packages.html).

## 10. שירותים

`svc` מריץ תוכניות ברקע ברציפות, ומפעיל אותן באתחול.

```sh
sudo svc new clock 'while true; do date; sleep 60; done'
sudo svc enable --now clock
svc
svc logs clock -f               # C-c כדי להפסיק לעקוב
sudo svc stop clock
```

עוד: [שירותים](services.html).

## 11. משתמשים ו-sudo

החשבון שלכם מריץ פקודות ניהול עם `sudo`, שמבקש את הסיסמה שלכם.

```sh
whoami
id
sudo useradd --sudo -c "Sam Smith" sam     # חשבון נוסף, שמורשה להשתמש ב-sudo
sudo passwd sam
```

עוד: [משתמשים ו-sudo](users.html).

## 12. התקני USB, כוננים וכרטיסי SD

חברו התקנים ל-Mac והעבירו אותם למכונה הווירטואלית מתפריט **USB** של UTM.
רכזות (hubs), מקלדות ועכברים עובדים ברגע שהם מופיעים.

```sh
usb                         # התקני ה-USB, כעץ של רכזות ויציאות
input                       # מקלדות, עכברים, טאבלטים
```

כונן USB נייד או כרטיס SD מעוגן תחת `/media` בתוך שנייה או שתיים, ומקבל סמל
בשולחן העבודה (שיעור 19):

```sh
lsblk
ls /media
cp ~/notes/todo.txt /media/MYSTICK/
eject /media/MYSTICK        # ואז נתקו אותו
```

עוד: [התקני USB](usb.html), [כוננים וכרטיסי SD](storage.html).

## 13. מסכים נוספים

תנו למכונה הווירטואלית מסך שני (ב-UTM: הוסיפו **Display** שהכרטיס שלו הוא
`virtio-gpu-pci`, ולא `virtio-ramfb`; ראו [מסכים](displays.html)). שולחן
העבודה נפרש על שניהם. שם, בחלון מסוף, `photon display` מציג אותם, `photon display
mirror` מציג את אותה תמונה בשניהם, ו-`photon display extend` הופך אותם שוב
לשולחן עבודה אחד. **Alt+Shift+Right** מעביר חלון למסך הבא. אם הכול נראה גדול
מדי באחד מהם, `photon display scale 75 2` מקטין את התצוגה במסך 2, ו-`photon
display scale 100 2` מחזיר אותה לקדמותה.

עוד: [יותר ממסך אחד](displays.html).

## 14. שמע

תנו למכונה הווירטואלית התקן שמע (ב-UTM: **Sound**), ואז:

```sh
sound test                  # שלושה צלילים
volume                      # הפלט, למשל: Volume: 50% on HDA Intel
volume 70
volume mute
volume unmute
beep 440 500
```

בשולחן העבודה, מקשי עוצמת השמע עובדים, והרמקול בשורת המשימות פותח בקרת עוצמה.

עוד: [שמע](sound.html).

## 15. Bluetooth

עם מתאם Bluetooth ב-USB שמועבר למכונה הווירטואלית, העבירו מקלדת, עכבר או
אוזניות למצב צימוד, ואז:

```sh
bluetooth scan
sudo bluetooth pair "MX Keys"   # לפי שם או כתובת
bluetooth
```

בפעם הראשונה, הפקודה מתקינה תמיכה ב-Bluetooth (כ-8 MB). בצימוד מקלדת מוצג
מספר: הקלידו אותו במקלדת ה-Bluetooth והקישו Enter. אוזניות מצומדות הופכות
ליעד שבו השמע מתנגן.

בשולחן העבודה, סמל ה-Bluetooth בשורת המשימות עושה את אותם הדברים.

עוד: [Bluetooth](bluetooth.html).

## 16. קובצי ה-dotfiles שלכם

Lepton קוראת קובצי הגדרות אמיתיים: `~/.zshrc`, `~/.spacemacs`,
`~/.tmux.conf`, שורת הפקודה של starship ו-`~/.gitconfig` שלכם.

```sh
keys                        # כל קיצורי המקשים שנטענו
keys tmux
```

עוד: [קובצי ה-dotfiles שלכם, בפעולה](dotfiles.html).

## 17. שדרוג לגרסה חדשה

כשיוצאת גרסה חדשה:

1. הורידו את ה-ISO החדש ובחרו אותו עבור כונן ה-**CD/DVD** של המכונה הווירטואלית.
2. הפעילו את המכונה הווירטואלית, התחברו, והריצו `sudo lepton-install`. הפקודה
   מוצאת את ה-Lepton שלכם ומשדרגת אותה.
3. `sudo poweroff`, הוציאו את ה-ISO והפעילו את המכונה הווירטואלית.

רק `LEPTON-OS` מוחלפת: הקבצים, האפליקציות, החשבונות וההגדרות שלכם נשארים.
אפשר גם לשדרג מתוך Lepton עם ISO שהורדתם:
`sudo lepton-install --iso lepton.iso`, ואז `sudo reboot`.

עוד: [עדכון Lepton](updating.html).

## 18. Firefox

Firefox רץ בשולחן העבודה. התקינו אותו עכשיו (כ-277 MB), כדי שיהיה מוכן
כשתגיעו לשם:

```sh
sudo app install firefox
```

הקצו למכונה הווירטואלית 4 GB זיכרון בשבילו. הוא מנגן גם וידאו ושמע.

עוד: [Firefox](firefox.html), [אפליקציות אחרות](apps.html).

## 19. שולחן העבודה

השלב האחרון: שולחן העבודה הגרפי של Lepton, עם שורת משימות, סמלים ותפריט
Start. כשתגיעו אליו:

- לחצו לחיצה כפולה על **Terminal** בשולחן העבודה, או הקישו **Alt+Return**.
  כל פקודה בסיור הזה עובדת בחלונות שלו.
- לחצו לחיצה כפולה על **Firefox**, או הריצו `firefox https://trylepton.app`
  בחלון מסוף.
- גררו חלונות בשורת הכותרת שלהם; **Alt+Tab** עובר ביניהם.
- ב-**Start** (או **C-Esc**) נמצאות האפליקציות. בשורת המשימות, ליד השעון,
  יש בקרת עוצמת שמע, וגם Wi-Fi ו-Bluetooth כשיש חומרה מתאימה.
- **Print** שומר צילום מסך ב-`~/Pictures` (**Super+Shift+3** במקלדת Mac),
  וכך גם `screenshot` בחלון מסוף.
- **Exit Desktop** בתפריט Start מחזיר למסוף הטקסט (וכך גם
  **C-Alt-Backspace**); שם, `sudo poweroff` מכבה את Lepton.

בדף [שולחן העבודה](desktop.html) נמצא המדריך המלא, וגם המראה הפשוט יותר,
`photon`. עכשיו הפעילו את שולחן העבודה, מחלון המכונה הווירטואלית (לא מחיבור
SSH):

```sh
classic
```

## לאן ממשיכים

- [פקודות](commands.html): כל פקודה והאפשרויות שלה.
- [קיצורי מקשים](keybindings.html): של העורך, של tmux ושל המעטפת.
- [מגבלות](limitations.html): מה ש-Lepton עדיין לא עושה.
