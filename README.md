# `cmake` for Mavericks

Kitware's CMake for Mac OS X 10.9 Mavericks.

Included: `cmake`, `ctest`, `cpack`.

Not included: `ccmake`, `cmake-gui`.

## HTTPS

`file(DOWNLOAD https://…)` and HTTPS `FetchContent` work. They go through openssl35 and trust what ca-certs
trusts: your keychain's roots and settings, together with ca-certs' bundle. `SSL_CERT_FILE` and
`SSL_CERT_DIR` are ignored. `TLS_CAINFO` (or `CMAKE_TLS_CAINFO`) still names the certificates to trust
for one download, and `TLS_VERIFY OFF` still turns verification off.

## Standalone archive

`cmake-VERSION-macos-universal.tar.gz` runs from wherever you unpack it, with nothing installed. It
carries its own openssl35 and ca-certs under `deps/`. Its ca-certs holds trust compiled when it was
built, from Mac OS X's own roots and ca-certs' bundle: it does not see your keychain's changes. The pkg
does. Keep the unpacked tree writable by you alone: if `deps/` or anything in it is group- or
world-writable, its openssl35 will not trust it, and uses an installed openssl35 and ca-certs instead,
or trusts nothing.

The pkg installs at `/usr/local/mavergreen/cmake`. It requires the openssl35 and ca-certs products and
refuses to install without them, so install those first. It uses the installed ca-certs, which follows
your keychain.
