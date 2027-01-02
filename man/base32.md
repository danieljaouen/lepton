## DESCRIPTION

Encode FILE (or standard input) in base32 (RFC 4648: the letters A-Z and
digits 2-7, padded with `=`), in lines of 76 characters. With `-d`,
decode base32 input instead; line breaks are ignored.

## OPTIONS

- `-d`, `--decode`: decode.
- `-i`, `--ignore-garbage`: when decoding, skip characters that aren't
  base32.
- `-w COLS`, `--wrap=COLS`: lines of COLS characters; 0 for one line.

## EXIT STATUS

0 on success, 1 if the input to `-d` is not valid base32.

## EXAMPLES

    base32 secret.bin
    echo NBSWY3DPBI====== | base32 -d

## SEE ALSO

base64(1), basenc(1)
