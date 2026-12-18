// SPDX-License-Identifier: MIT
// fuzz_http.c - what dialectsh's http (core/mod_http.c) gives curl and mbedTLS from the network, offline: the input is
// everything the server sends. curl gets an already connected socket (one end of a socketpair;
// CURLOPT_OPENSOCKETFUNCTION and CURLOPT_SOCKOPTFUNCTION, the hooks mod_http.c uses for its policy check) whose other
// end holds the input, and runs one transfer with mod_http.c's options: HTTP/1.1 only, no redirects followed,
// Accept-Encoding "gzip, zstd" (or none), a body cap (maxSize) and the 1 MiB header cap enforced in the callbacks as
// mod_http.c does. Modes:
//   0 http://    1 https:// without verification (insecure = true: the handshake goes on past the certificate)
//   2 https:// verified against a CA given as a blob (cablob, as caFile), so the server's chain is parsed and checked
//   3 a Location header: curl's URL parser resolving the input against a base (dhttp.url(text, base))
//   4 a certificate or CA file: mbedTLS's X.509 parser (PEM or DER), as a cablob is parsed
// mbedTLS's entropy is a fixed sequence here, so a run can be repeated. Input: a byte (mode: its value % 5, flags:
// its value / 5), then the data. MIT
#define _GNU_SOURCE
#include <curl/curl.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
#include "mbedtls/x509_crt.h"
#include "fz.h"

static uint64_t rs;
int mbedtls_hardware_poll(void *d, unsigned char *out, size_t len, size_t *olen) {
  (void)d;
  for (size_t i = 0; i < len; i++) {
    rs = rs * 6364136223846793005ULL + 1442695040888963407ULL;
    out[i] = (unsigned char)(rs >> 56);
  }
  *olen = len;
  return 0;
}

// a CA made for these tests (openssl req -x509, P-256), the issuer of the server certificate in corpus/http
static const char CA[] = "-----BEGIN CERTIFICATE-----\n"
                         "MIIBjzCCATWgAwIBAgIUafOpWOy5CH6yfZ4MNFi8afSy7F8wCgYIKoZIzj0EAwIw\n"
                         "HDEaMBgGA1UEAwwRZGlhbGVjdHNoIGZ1enogQ0EwIBcNMjYxMjA5MTUzNzI3WhgP\n"
                         "MjEyNjExMTUxNTM3MjdaMBwxGjAYBgNVBAMMEWRpYWxlY3RzaCBmdXp6IENBMFkw\n"
                         "EwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEV5mGm9xjn9VcfUGVFDPCbSxHfCTo2zfv\n"
                         "0iXlD4kYsUCWVqxpykEvwfwKb0xDqlztkYWkTxWCom3/yYAyyHxAR6NTMFEwHQYD\n"
                         "VR0OBBYEFPcDVP42/Y+hsAtEJ2PKGlxOwHDzMB8GA1UdIwQYMBaAFPcDVP42/Y+h\n"
                         "sAtEJ2PKGlxOwHDzMA8GA1UdEwEB/wQFMAMBAf8wCgYIKoZIzj0EAwIDSAAwRQIg\n"
                         "dMaYoSocB4Jtns5ckcHLnkszcGp/LPLYkDlSH9ZsYH0CIQDibdoVq6mAbi14Dqz8\n"
                         "P6SPLY4//fVl4qAcRplUsz6l9g==\n"
                         "-----END CERTIFICATE-----\n";

static int ready = -1; // the connected socket curl gets, once
static curl_socket_t opensock(void *u, curlsocktype p, struct curl_sockaddr *a) {
  (void)u;
  (void)p;
  (void)a;
  int s = ready;
  ready = -1;
  return s >= 0 ? s : CURL_SOCKET_BAD;
}
static int sockopt(void *u, curl_socket_t s, curlsocktype p) {
  (void)u;
  (void)s;
  (void)p;
  return CURL_SOCKOPT_ALREADY_CONNECTED;
}
typedef struct {
  long long body, max, hdr, hmax;
} Cap;
// over the cap: 0 ends the transfer (CURLE_WRITE_ERROR), as mod_http.c's onwrite and onheader do
static size_t onwrite(char *p, size_t s, size_t n, void *u) {
  Cap *c = u;
  (void)p;
  c->body += (long long)(s * n);
  return c->max >= 0 && c->body > c->max ? 0 : s * n;
}
static size_t onheader(char *p, size_t s, size_t n, void *u) {
  Cap *c = u;
  (void)p;
  c->hdr += (long long)(s * n);
  return c->hdr > c->hmax ? 0 : s * n;
}

static void transfer(int mode, const uint8_t *d, size_t n, uint8_t fl) {
  int sv[2];
  if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, sv))
    return;
  int big = 1 << 20;
  setsockopt(sv[1], SOL_SOCKET, SO_SNDBUF, &big, sizeof big);
  setsockopt(sv[0], SOL_SOCKET, SO_RCVBUF, &big, sizeof big);
  fcntl(sv[1], F_SETFL, O_NONBLOCK);
  size_t o = 0;
  while (o < n) {
    ssize_t w = write(sv[1], d + o, n - o);
    if (w <= 0)
      break;
    o += (size_t)w;
  }
  shutdown(sv[1], SHUT_WR);
  ready = sv[0];
  CURL *e = curl_easy_init();
  Cap c = {0, fl & 2 ? 1024 : 64 << 20, 0, 1 << 20};
  if (e) {
    curl_easy_setopt(e, CURLOPT_URL, mode ? "https://127.0.0.1/fuzz" : "http://127.0.0.1/fuzz");
    curl_easy_setopt(e, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(e, CURLOPT_PROTOCOLS_STR, "http,https");
    curl_easy_setopt(e, CURLOPT_REDIR_PROTOCOLS_STR, "http,https");
    curl_easy_setopt(e, CURLOPT_FOLLOWLOCATION, 0L);
    curl_easy_setopt(e, CURLOPT_HTTP_VERSION, (long)CURL_HTTP_VERSION_1_1);
    curl_easy_setopt(e, CURLOPT_WRITEFUNCTION, onwrite);
    curl_easy_setopt(e, CURLOPT_WRITEDATA, &c);
    curl_easy_setopt(e, CURLOPT_HEADERFUNCTION, onheader);
    curl_easy_setopt(e, CURLOPT_HEADERDATA, &c);
    curl_easy_setopt(e, CURLOPT_OPENSOCKETFUNCTION, opensock);
    curl_easy_setopt(e, CURLOPT_SOCKOPTFUNCTION, sockopt);
    curl_easy_setopt(e, CURLOPT_USERAGENT, "dialectsh");
    curl_easy_setopt(e, CURLOPT_SUPPRESS_CONNECT_HEADERS, 1L);
    curl_easy_setopt(e, CURLOPT_CONNECTTIMEOUT_MS, 2000L);
    curl_easy_setopt(e, CURLOPT_TIMEOUT_MS, 3000L);
    curl_easy_setopt(e, CURLOPT_PROXY, "");
    curl_easy_setopt(e, CURLOPT_NOPROXY, "");
    if (fl & 1)
      curl_easy_setopt(e, CURLOPT_NOBODY, 1L);
    if (!(fl & 4))
      curl_easy_setopt(e, CURLOPT_ACCEPT_ENCODING, "gzip, zstd");
    if (mode == 1) {
      curl_easy_setopt(e, CURLOPT_SSL_VERIFYPEER, 0L);
      curl_easy_setopt(e, CURLOPT_SSL_VERIFYHOST, 0L);
    }
    if (mode == 2) {
      struct curl_blob b = {(void *)CA, sizeof CA - 1, CURL_BLOB_COPY};
      curl_easy_setopt(e, CURLOPT_CAINFO_BLOB, &b);
    }
    curl_easy_perform(e);
    curl_easy_cleanup(e);
  }
  if (ready >= 0)
    close(ready);
  ready = -1;
  close(sv[1]);
}

int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n) {
  static int init;
  if (!init) {
    signal(SIGPIPE, SIG_IGN);
    if (curl_global_init(CURL_GLOBAL_DEFAULT))
      abort();
    init = 1;
  }
  if (!n)
    return 0;
  uint8_t fl = d[0];
  int mode = fl % 5;
  d++;
  n--;
  rs = 1;
  if (mode < 3)
    transfer(mode, d, n, (uint8_t)(fl / 5)); // flags: 1 HEAD, 2 a 1 KiB body cap, 4 no Accept-Encoding
  else if (mode == 3) {
    // the Location of a redirect, resolved against the request's URL as lib/rt/dsh_http.lua does
    char *t = strndup((const char *)d, n);
    CURLU *u = curl_url();
    char *v = NULL;
    if (t && u && !curl_url_set(u, CURLUPART_URL, "https://user@localhost:8443/a/b/c?q=1#f", 0) &&
        !curl_url_set(u, CURLUPART_URL, t, 0)) {
      static const CURLUPart P[] = {CURLUPART_URL,  CURLUPART_SCHEME,   CURLUPART_HOST,
                                    CURLUPART_PORT, CURLUPART_PATH,     CURLUPART_QUERY,
                                    CURLUPART_USER, CURLUPART_PASSWORD, CURLUPART_ZONEID};
      for (size_t i = 0; i < sizeof P / sizeof *P; i++) {
        if (!curl_url_get(u, P[i], &v, P[i] == CURLUPART_PORT ? CURLU_DEFAULT_PORT : 0))
          curl_free(v);
        v = NULL;
      }
    }
    curl_url_cleanup(u);
    free(t);
  } else {
    // PEM needs the terminating NUL in its length, as mbedtls_x509_crt_parse asks
    uint8_t *b = malloc(n + 1);
    if (!b)
      return 0;
    memcpy(b, d, n);
    b[n] = 0;
    mbedtls_x509_crt c;
    mbedtls_x509_crt_init(&c);
    mbedtls_x509_crt_parse(&c, b, n + (n && memmem(b, n, "-----BEGIN", 10) ? 1 : 0));
    char info[2048];
    if (c.raw.p)
      mbedtls_x509_crt_info(info, sizeof info, "", &c);
    mbedtls_x509_crt_free(&c);
    free(b);
  }
  return 0;
}
