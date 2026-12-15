#!/bin/sh
# regen-curlcfg.sh CURLSRC: for maintainers only (needs cmake and a C compiler). Remakes core/curl_config.h from the
# curl release tree CURLSRC (the unpacked curl-8.23.0 tarball, which has CMakeLists.txt). build.sh never runs it; the
# result is committed, as the awk parser is. Linux, glibc or musl. SPDX-License-Identifier: MIT
set -eu; case $0 in */*) cd "${0%/*}/";; esac
S=${1:?usage: regen-curlcfg.sh CURLSRC}; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
# HTTP and HTTPS only; no HTTP/2, alt-svc, HSTS, NTLM, Kerberos, DoH, WebSockets, libpsl, netrc, cookie files, file://.
# TLS and the codecs are configured off here and switched on below (build.sh compiles mbedTLS, zlib and zstd itself)
cmake -S "$S" -B "$W" -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_CURL_EXE=OFF -DBUILD_TESTING=OFF \
  -DBUILD_LIBCURL_DOCS=OFF -DBUILD_MISC_DOCS=OFF -DENABLE_CURL_MANUAL=OFF -DHTTP_ONLY=ON -DCURL_ENABLE_SSL=OFF \
  -DCURL_DISABLE_ALTSVC=ON -DCURL_DISABLE_HSTS=ON -DCURL_DISABLE_NTLM=ON -DCURL_DISABLE_KERBEROS_AUTH=ON \
  -DCURL_DISABLE_NEGOTIATE_AUTH=ON -DCURL_DISABLE_AWS=ON -DCURL_DISABLE_DOH=ON -DCURL_DISABLE_WEBSOCKETS=ON \
  -DCURL_DISABLE_DICT=ON -DCURL_DISABLE_FTP=ON -DCURL_DISABLE_GOPHER=ON -DCURL_DISABLE_IMAP=ON -DCURL_DISABLE_MQTT=ON \
  -DCURL_DISABLE_POP3=ON -DCURL_DISABLE_RTSP=ON -DCURL_DISABLE_SMTP=ON -DCURL_DISABLE_TELNET=ON -DCURL_DISABLE_TFTP=ON \
  -DCURL_DISABLE_SMB=ON -DCURL_DISABLE_LIBCURL_OPTION=ON -DCURL_DISABLE_GETOPTIONS=ON \
  -DCURL_DISABLE_IPFS=ON -DCURL_DISABLE_NETRC=ON -DCURL_DISABLE_COOKIES=ON -DCURL_DISABLE_FILE=ON \
  -DCURL_DISABLE_DIGEST_AUTH=ON -DCURL_DISABLE_SHA512_256=ON -DCURL_DISABLE_PROGRESS_METER=ON \
  -DCURL_DISABLE_VERBOSE_STRINGS=ON -DCURL_DISABLE_MIME=OFF -DCURL_DISABLE_FORM_API=ON -DCURL_DISABLE_BINDLOCAL=ON \
  -DCURL_DISABLE_HEADERS_API=OFF -DCURL_DISABLE_PARSEDATE=OFF -DCURL_DISABLE_SHUFFLE_DNS=ON \
  -DCURL_DISABLE_OPENSSL_AUTO_LOAD_CONFIG=ON -DCURL_DISABLE_INSTALL=ON -DCURL_DISABLE_CA_SEARCH=ON \
  -DCURL_USE_LIBPSL=OFF -DUSE_LIBIDN2=OFF -DCURL_ZLIB=OFF -DCURL_BROTLI=OFF -DCURL_ZSTD=OFF -DUSE_NGHTTP2=OFF \
  -DCURL_USE_LIBSSH2=OFF -DCURL_USE_LIBSSH=OFF -DCURL_USE_GSSAPI=OFF -DENABLE_UNIX_SOCKETS=OFF -DENABLE_IPV6=ON \
  -DCURL_CA_BUNDLE=none -DCURL_CA_PATH=none -DCURL_CA_FALLBACK=OFF -DENABLE_THREADED_RESOLVER=ON -DUSE_ECH=OFF \
  -DUSE_HTTPSRR=OFF -DUSE_SSLS_EXPORT=OFF >"$W/log" 2>&1 || { tail -30 "$W/log"; exit 1; }
{ echo '/* core/curl_config.h: made by core/regen-curlcfg.sh from curl 8.23.0 cmake on Linux; do not edit */'
  # portable across glibc and musl: no CA paths baked in, no glibc-only calls (curl falls back), strerror_r by libc
  sed -e 's/^#define CURL_OS .*/#define CURL_OS "Linux"/' -e 's/^#define OS .*/#define OS "Linux"/' \
    -e '/^#define CURL_CA_BUNDLE /d' -e '/^#define CURL_CA_PATH /d' -e '/^#define HAVE_ARC4RANDOM /d' \
    -e '/^#define HAVE_MEMSET_EXPLICIT /d' -e '/^#define HAVE_LINUX_TCP_H /d' -e '/^#define HAVE_GLIBC_STRERROR_R /d' "$W/lib/curl_config.h"
  cat <<'X'
/* added by regen-curlcfg.sh: build.sh compiles mbedTLS (core/mbedtls_config.h), zlib and zstd itself */
#define USE_MBEDTLS 1
#define CURL_DEFAULT_SSL_BACKEND "mbedtls"
#define HAVE_LIBZ 1
#define HAVE_ZLIB_H 1
#define HAVE_ZSTD 1
#ifdef __GLIBC__
/* musl's own headers have no linux/; netinet/tcp.h is enough there */
#define HAVE_LINUX_TCP_H 1
#define HAVE_GLIBC_STRERROR_R 1
#else
#define HAVE_POSIX_STRERROR_R 1
#endif
/* the sizes above are of LP64 Linux (x86_64, aarch64, riscv64) */
#if defined(__SIZEOF_LONG__) && __SIZEOF_LONG__ != SIZEOF_LONG
#error "core/curl_config.h is for LP64 Linux; run core/regen-curlcfg.sh on this target"
#endif
X
} > curl_config.h
echo "core/curl_config.h: $(grep -c '^#define' curl_config.h) defines"
