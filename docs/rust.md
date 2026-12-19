---
title: Rust and C
order: 9
section: dev
summary: Install Rust's cargo and a C compiler, and build programs with them.
---

# Rust and C

Rust installs as an [Alpine package](apps.html#any-alpine-package).
`cargo` brings Rust and a C compiler with it (about 212 MB to download,
575 MB installed):

```sh
sudo app install cargo
cargo new hello && cd hello
cargo run
./target/release/hello               # after cargo build --release
```

Crates whose build scripts compile C work too. A crate that needs a C
library's headers (OpenSSL's, say) doesn't: choose one that needs none,
such as `rustls`.

To compile C of your own, use the same compiler:

```sh
app run cargo cc hello.c -o hello
```
