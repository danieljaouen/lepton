## DESCRIPTION

Print the prime factors of each NUMBER (or of the numbers on standard
input), smallest first: `12: 2 2 3`. Numbers of any size are factored:
small factors by trial division, large ones by Pollard's rho after a
Miller-Rabin primality test.

## OPTIONS

- `-h`, `--exponents`: print repeated factors as powers: `360: 2^3 3^2
  5`.

## EXIT STATUS

0 on success, 1 if a NUMBER is not a whole number.

## EXAMPLES

    factor 360
    factor 18446744073709551617
    seq 2 20 | factor

## SEE ALSO

seq(1), expr(1)
