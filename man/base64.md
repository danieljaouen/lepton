## DESCRIPTION

Encode FILE (or standard input) in base64, in lines of 76 characters.
With `-d`, decode base64 input instead (line breaks are ignored).

## OPTIONS

- `-d`, `--decode`: decode.
- `-i`, `--ignore-garbage`: when decoding, skip characters that aren't
  base64.
- `-w COLS`, `--wrap=COLS`: lines of COLS characters; 0 for one line.

## EXIT STATUS

0 on success, 1 if the input to `-d` is not valid base64.

## EXAMPLES

    base64 key.bin > key.txt
    base64 -w 0 image.png
    echo aGVsbG8K | base64 -d

## SEE ALSO

base32(1), basenc(1), hexdump(1), sha256sum(1)
