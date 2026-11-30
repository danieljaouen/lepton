## DESCRIPTION

Dump the bytes of each FILE (or standard input) as numbers or
characters, 16 to a line, each line headed by the offset of its first
byte, as GNU od does:

```
$ printf 'hello\n' | od -c -t x1
0000000   h   e   l   l   o  \n
         68  65  6c  6c  6f  0a
0000006
```

Each type asked for gets a line of its own, lined up under the others;
the last line is the offset after the end. A line the same as the one
before is shown as `*` (`-v` shows them all).

## OPTIONS

- `-t TYPE`: show the bytes as TYPE (any number of `-t`): `c`
  (characters: C escapes such as `\n` and `\0`, octal for the rest),
  `a` (named characters: `nl`, `sp`, `nul`), or a number type, `o`
  (octal), `x` (hex), `u` (unsigned) or `d` (signed decimal), with a
  size in bytes: `1`, `2`, `4` or `8` (or `C`, `S`, `I`, `L`): `x1`,
  `d4`. Numbers are little-endian. A `z` after a number type adds the
  line's printable characters at its end (`-t x1z`). The default is
  `-t o2`.
- `-b`, `-c`, `-d`, `-o`, `-s`, `-x`: `-t o1`, `-t c`, `-t u2`, `-t o2`,
  `-t d2`, `-t x2`.
- `-A RADIX`: offsets in `o` (octal, the default), `d` (decimal), `x`
  (hex), or `n` (none).
- `-j N`: skip the first N bytes; `-N N`: dump only N bytes. N may have
  a suffix: `512b`, `4K`, `1M`, or be hex (`0x100`).
- `-w N`: N bytes a line (16).
- `-v`: show every line, repeated ones too.

## EXAMPLES

    od -c file.txt
    od -A x -t x1z image.png | head
    printf 'hi\n' | od -b
    od -j 510 -N 2 -t x1 disk.img

## SEE ALSO

dd(1), grep(1), cat(1)
