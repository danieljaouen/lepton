## DESCRIPTION

Encode FILE (or standard input) in the encoding an option names, or
decode it with `-d`, in lines of 76 characters.

## OPTIONS

- `--base64`: base64 (as base64(1)); `--base64url`: with `-` and `_`,
  safe in URLs and file names.
- `--base32`: base32 (as base32(1)); `--base32hex`: with the digits and
  A-V.
- `--base16`: hexadecimal, upper case.
- `--base2msbf`, `--base2lsbf`: bits, each byte's most (least)
  significant first.
- `--z85`: ZeroMQ's Z85 (input a multiple of 4 bytes to encode, of 5
  characters to decode).
- `-d`, `--decode`: decode.
- `-i`, `--ignore-garbage`: when decoding, skip characters outside the
  encoding.
- `-w COLS`, `--wrap=COLS`: lines of COLS characters; 0 for one line.

## EXIT STATUS

0 on success, 1 if the input could not be decoded or no encoding was
named.

## EXAMPLES

    basenc --base64url token.bin
    printf hello | basenc --base16
    basenc --base2msbf -w 8 byte.bin

## SEE ALSO

base64(1), base32(1), hexdump(1)
