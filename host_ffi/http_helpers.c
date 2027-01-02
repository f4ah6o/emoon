#define _POSIX_C_SOURCE 200809L
#define _DEFAULT_SOURCE

#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#ifdef __APPLE__
#include <dlfcn.h>
#else
#include <openssl/err.h>
#include <openssl/ssl.h>
#include <openssl/x509v3.h>
#endif

#include "moonbit.h"

/*
 * Pure C11 async HTTP/HTTPS client for emoon (POSIX + OpenSSL on Linux,
 * dlopen libcurl on macOS; zero C++ dependencies).
 */

static moonbit_bytes_t http_make_bytes(const void *data, size_t len) {
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)len, 0);
  if (len > 0 && data != NULL) {
    memcpy(out, data, len);
  }
  return out;
}

static moonbit_bytes_t http_make_cstr(const char *s) {
  if (!s) return http_make_bytes("", 0);
  return http_make_bytes(s, strlen(s));
}

typedef struct {
  char *data;
  size_t len;
  size_t cap;
} http_buf_t;

static int http_buf_reserve(http_buf_t *b, size_t add) {
  if (b->len + add + 1 <= b->cap) return 1;
  size_t ncap = b->cap ? b->cap * 2 : 256;
  while (ncap < b->len + add + 1) ncap *= 2;
  char *p = (char *)realloc(b->data, ncap);
  if (!p) return 0;
  b->data = p;
  b->cap = ncap;
  return 1;
}

static int http_buf_append(http_buf_t *b, const void *src, size_t n) {
  if (!http_buf_reserve(b, n)) return 0;
  if (n > 0) memcpy(b->data + b->len, src, n);
  b->len += n;
  b->data[b->len] = '\0';
  return 1;
}

static int http_buf_append_str(http_buf_t *b, const char *s) {
  return http_buf_append(b, s, strlen(s));
}

static int http_buf_append_json_str(http_buf_t *b, const char *s, size_t n) {
  if (!http_buf_append(b, "\"", 1)) return 0;
  for (size_t i = 0; i < n; i++) {
    unsigned char c = (unsigned char)s[i];
    if (c == '"' || c == '\\') {
      char esc[2] = {'\\', (char)c};
      if (!http_buf_append(b, esc, 2)) return 0;
    } else if (c == '\n') {
      if (!http_buf_append(b, "\\n", 2)) return 0;
    } else if (c == '\r') {
      if (!http_buf_append(b, "\\r", 2)) return 0;
    } else if (c == '\t') {
      if (!http_buf_append(b, "\\t", 2)) return 0;
    } else if (c < 0x20) {
      char esc[7];
      snprintf(esc, sizeof(esc), "\\u%04x", c);
      if (!http_buf_append(b, esc, 6)) return 0;
    } else {
      if (!http_buf_append(b, &c, 1)) return 0;
    }
  }
  return http_buf_append(b, "\"", 1);
}

static int http_buf_append_b64(http_buf_t *b, const uint8_t *in, size_t len) {
  static const char tbl[65] =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  size_t out_len = ((len + 2) / 3) * 4;
  if (!http_buf_reserve(b, out_len)) return 0;
  char *out = b->data + b->len;
  size_t i = 0, o = 0;
  while (i < len) {
    uint32_t a = in[i++];
    uint32_t bb = (i < len) ? in[i++] : 0;
    uint32_t c = (i < len) ? in[i++] : 0;
    uint32_t triple = (a << 16) | (bb << 8) | c;
    out[o++] = tbl[(triple >> 18) & 0x3f];
    out[o++] = tbl[(triple >> 12) & 0x3f];
    out[o++] = tbl[(triple >> 6) & 0x3f];
    out[o++] = tbl[triple & 0x3f];
  }
  if (len % 3 == 1) {
    out[out_len - 1] = '=';
    out[out_len - 2] = '=';
  } else if (len % 3 == 2) {
    out[out_len - 1] = '=';
  }
  b->len += out_len;
  b->data[b->len] = '\0';
  return 1;
}

static void json_skip_ws(const char *s, size_t len, size_t *pos) {
  while (*pos < len && (s[*pos] == ' ' || s[*pos] == '\t' || s[*pos] == '\r' || s[*pos] == '\n')) {
    (*pos)++;
  }
}

static char *json_parse_string(const char *s, size_t len, size_t *pos) {
  json_skip_ws(s, len, pos);
  if (*pos >= len || s[*pos] != '"') return NULL;
  (*pos)++;
  http_buf_t b = {0};
  while (*pos < len && s[*pos] != '"') {
    if (s[*pos] == '\\' && *pos + 1 < len) {
      (*pos)++;
      char c = s[(*pos)++];
      switch (c) {
        case '"': http_buf_append(&b, "\"", 1); break;
        case '\\': http_buf_append(&b, "\\", 1); break;
        case '/': http_buf_append(&b, "/", 1); break;
        case 'n': http_buf_append(&b, "\n", 1); break;
        case 'r': http_buf_append(&b, "\r", 1); break;
        case 't': http_buf_append(&b, "\t", 1); break;
        case 'b': http_buf_append(&b, "\b", 1); break;
        case 'f': http_buf_append(&b, "\f", 1); break;
        case 'u': {
          if (*pos + 4 <= len) {
            unsigned int cp = 0;
            for (int k = 0; k < 4; k++) {
              char h = s[(*pos)++];
              cp <<= 4;
              if (h >= '0' && h <= '9') cp |= (unsigned int)(h - '0');
              else if (h >= 'a' && h <= 'f') cp |= (unsigned int)(h - 'a' + 10);
              else if (h >= 'A' && h <= 'F') cp |= (unsigned int)(h - 'A' + 10);
            }
            if (cp < 0x80) {
              char ch = (char)cp;
              http_buf_append(&b, &ch, 1);
            } else if (cp < 0x800) {
              char u8[2] = {(char)(0xc0 | (cp >> 6)), (char)(0x80 | (cp & 0x3f))};
              http_buf_append(&b, u8, 2);
            } else {
              char u8[3] = {(char)(0xe0 | (cp >> 12)), (char)(0x80 | ((cp >> 6) & 0x3f)),
                            (char)(0x80 | (cp & 0x3f))};
              http_buf_append(&b, u8, 3);
            }
          }
          break;
        }
        default: http_buf_append(&b, &c, 1); break;
      }
    } else {
      http_buf_append(&b, &s[*pos], 1);
      (*pos)++;
    }
  }
  if (*pos >= len || s[*pos] != '"') {
    free(b.data);
    return NULL;
  }
  (*pos)++;
  if (!b.data) return strdup("");
  return b.data;
}

typedef struct {
  char *key;
  char *val;
} http_kv_t;

static http_kv_t *json_parse_kv_object(const char *s, size_t len, size_t *out_count) {
  *out_count = 0;
  if (!s || len == 0) return NULL;
  size_t pos = 0;
  json_skip_ws(s, len, &pos);
  if (pos >= len || s[pos] != '{') return NULL;
  pos++;
  size_t cap = 8, count = 0;
  http_kv_t *arr = (http_kv_t *)malloc(cap * sizeof(http_kv_t));
  if (!arr) return NULL;
  json_skip_ws(s, len, &pos);
  if (pos < len && s[pos] == '}') {
    *out_count = 0;
    return arr;
  }
  while (pos < len) {
    char *k = json_parse_string(s, len, &pos);
    if (!k) break;
    json_skip_ws(s, len, &pos);
    if (pos >= len || s[pos] != ':') {
      free(k);
      break;
    }
    pos++;
    char *v = json_parse_string(s, len, &pos);
    if (!v) {
      free(k);
      break;
    }
    if (count + 1 >= cap) {
      cap *= 2;
      http_kv_t *n = (http_kv_t *)realloc(arr, cap * sizeof(http_kv_t));
      if (!n) {
        free(k);
        free(v);
        break;
      }
      arr = n;
    }
    arr[count].key = k;
    arr[count].val = v;
    count++;
    json_skip_ws(s, len, &pos);
    if (pos < len && s[pos] == ',') {
      pos++;
      continue;
    }
    break;
  }
  *out_count = count;
  return arr;
}

static void free_http_kv_array(http_kv_t *arr, size_t count) {
  if (!arr) return;
  for (size_t i = 0; i < count; i++) {
    free(arr[i].key);
    free(arr[i].val);
  }
  free(arr);
}

#ifndef __APPLE__
static void http_set_nonblock(int fd) {
  int flags = fcntl(fd, F_GETFL);
  if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
}
#endif

#define HTTP_MAX_SLOTS 64
#define HTTP_MAX_BODY_BYTES (32 * 1024 * 1024)

typedef struct {
  int in_use;
  int id;
  volatile int done;
  volatile int aborted;

  char *method;
  char *url;
  http_kv_t *req_headers;
  size_t req_headers_count;
  uint8_t *req_body;
  size_t req_body_len;
  int timeout_ms;
  int follow_redirects;

  int ok;
  int status;
  char *status_text;
  char *final_url;
  http_kv_t *resp_headers;
  size_t resp_headers_count;
  size_t resp_headers_cap;
  http_buf_t resp_body;
  char *error;
} http_slot_t;

static pthread_mutex_t g_http_mu = PTHREAD_MUTEX_INITIALIZER;
static http_slot_t g_http_slots[HTTP_MAX_SLOTS];
static int g_http_next_id = 1;

/*
 * HTTP completion wake pipe. The pipe itself lives in posix_os_helpers.c so
 * that posix_os_helpers.o has no link-time dependency on this file (which on
 * Linux references OpenSSL, while host_ffi test executables link without
 * -lssl/-lcrypto). Workers only write one byte after marking their slot done.
 */
extern void emoon_ffi_http_wake_init(void);
extern void emoon_ffi_http_wake_signal(void);

static void http_slot_free_contents(http_slot_t *s) {
  free(s->method);
  free(s->url);
  free_http_kv_array(s->req_headers, s->req_headers_count);
  free(s->req_body);
  free(s->status_text);
  free(s->final_url);
  free_http_kv_array(s->resp_headers, s->resp_headers_count);
  free(s->resp_body.data);
  free(s->error);
  memset(s, 0, sizeof(*s));
}

static void http_add_resp_header(http_slot_t *s, const char *k, size_t kl,
                                 const char *v, size_t vl) {
  if (s->resp_headers_count >= s->resp_headers_cap) {
    size_t ncap = s->resp_headers_cap ? s->resp_headers_cap * 2 : 16;
    http_kv_t *n = (http_kv_t *)realloc(s->resp_headers, ncap * sizeof(http_kv_t));
    if (!n) return;
    s->resp_headers = n;
    s->resp_headers_cap = ncap;
  }
  char *ks = (char *)malloc(kl + 1);
  char *vs = (char *)malloc(vl + 1);
  if (!ks || !vs) { free(ks); free(vs); return; }
  for (size_t i = 0; i < kl; i++) ks[i] = (char)tolower((unsigned char)k[i]);
  ks[kl] = '\0';
  memcpy(vs, v, vl);
  vs[vl] = '\0';
  s->resp_headers[s->resp_headers_count].key = ks;
  s->resp_headers[s->resp_headers_count].val = vs;
  s->resp_headers_count++;
}

#ifdef __APPLE__
typedef void CURL;
typedef int CURLcode;
struct curl_slist {
  char *data;
  struct curl_slist *next;
};
typedef size_t (*curl_write_cb)(char *ptr, size_t size, size_t nmemb, void *userdata);
typedef int (*curl_xferinfo_cb)(void *clientp, long long dltotal, long long dlnow,
                                long long ultotal, long long ulnow);

static void *g_curl_handle = NULL;
static CURL *(*p_curl_easy_init)(void) = NULL;
static void (*p_curl_easy_cleanup)(CURL *) = NULL;
static CURLcode (*p_curl_easy_setopt)(CURL *, int, ...) = NULL;
static CURLcode (*p_curl_easy_perform)(CURL *) = NULL;
static CURLcode (*p_curl_easy_getinfo)(CURL *, int, ...) = NULL;
static const char *(*p_curl_easy_strerror)(CURLcode) = NULL;
static struct curl_slist *(*p_curl_slist_append)(struct curl_slist *, const char *) = NULL;
static void (*p_curl_slist_free_all)(struct curl_slist *) = NULL;

static int load_libcurl(void) {
  if (g_curl_handle) return 1;
  g_curl_handle = dlopen("/usr/lib/libcurl.4.dylib", RTLD_LAZY);
  if (!g_curl_handle) return 0;
  p_curl_easy_init = dlsym(g_curl_handle, "curl_easy_init");
  p_curl_easy_cleanup = dlsym(g_curl_handle, "curl_easy_cleanup");
  p_curl_easy_setopt = dlsym(g_curl_handle, "curl_easy_setopt");
  p_curl_easy_perform = dlsym(g_curl_handle, "curl_easy_perform");
  p_curl_easy_getinfo = dlsym(g_curl_handle, "curl_easy_getinfo");
  p_curl_easy_strerror = dlsym(g_curl_handle, "curl_easy_strerror");
  p_curl_slist_append = dlsym(g_curl_handle, "curl_slist_append");
  p_curl_slist_free_all = dlsym(g_curl_handle, "curl_slist_free_all");
  return p_curl_easy_init && p_curl_easy_cleanup && p_curl_easy_setopt &&
         p_curl_easy_perform && p_curl_easy_getinfo && p_curl_slist_append &&
         p_curl_slist_free_all;
}

static size_t mac_write_cb(char *ptr, size_t size, size_t nmemb, void *userdata) {
  http_slot_t *s = (http_slot_t *)userdata;
  if (s->aborted) return 0;
  size_t total = size * nmemb;
  if (s->resp_body.len + total > HTTP_MAX_BODY_BYTES) return 0;
  if (!http_buf_append(&s->resp_body, ptr, total)) return 0;
  return total;
}

static size_t mac_header_cb(char *ptr, size_t size, size_t nmemb, void *userdata) {
  http_slot_t *s = (http_slot_t *)userdata;
  size_t total = size * nmemb;
  if (total >= 5 && strncasecmp(ptr, "HTTP/", 5) == 0) {
    free_http_kv_array(s->resp_headers, s->resp_headers_count);
    s->resp_headers = NULL;
    s->resp_headers_count = 0;
    s->resp_headers_cap = 0;
    const char *sp = memchr(ptr, ' ', total);
    if (sp) {
      while ((size_t)(sp - ptr) < total && *sp == ' ') sp++;
      const char *sp2 = memchr(sp, ' ', total - (size_t)(sp - ptr));
      if (sp2) {
        const char *st = sp2 + 1;
        size_t sl = total - (size_t)(st - ptr);
        while (sl > 0 && (st[sl - 1] == '\r' || st[sl - 1] == '\n')) sl--;
        free(s->status_text);
        s->status_text = (char *)malloc(sl + 1);
        if (s->status_text) {
          memcpy(s->status_text, st, sl);
          s->status_text[sl] = '\0';
        }
      }
    }
    return total;
  }
  const char *colon = memchr(ptr, ':', total);
  if (colon) {
    size_t kl = (size_t)(colon - ptr);
    const char *v = colon + 1;
    size_t vl = total - kl - 1;
    while (vl > 0 && (*v == ' ' || *v == '\t')) { v++; vl--; }
    while (vl > 0 && (v[vl - 1] == '\r' || v[vl - 1] == '\n')) vl--;
    http_add_resp_header(s, ptr, kl, v, vl);
  }
  return total;
}

static int mac_xfer_cb(void *clientp, long long a, long long b, long long c, long long d) {
  (void)a; (void)b; (void)c; (void)d;
  http_slot_t *s = (http_slot_t *)clientp;
  return s->aborted ? 1 : 0;
}

static void http_execute(http_slot_t *s) {
  if (!load_libcurl()) {
    s->ok = 0;
    s->error = strdup("libcurl unavailable");
    return;
  }
  CURL *curl = p_curl_easy_init();
  if (!curl) {
    s->ok = 0;
    s->error = strdup("curl_easy_init failed");
    return;
  }
  enum {
    OPT_URL = 10002,
    OPT_WRITEDATA = 10001,
    OPT_WRITEFUNCTION = 20011,
    OPT_HEADERDATA = 10029,
    OPT_HEADERFUNCTION = 20079,
    OPT_HTTPHEADER = 10023,
    OPT_CUSTOMREQUEST = 10036,
    OPT_POSTFIELDS = 10015,
    OPT_POSTFIELDSIZE = 60,
    OPT_FOLLOWLOCATION = 52,
    OPT_MAXREDIRS = 68,
    OPT_TIMEOUT_MS = 155,
    OPT_NOSIGNAL = 99,
    OPT_NOPROGRESS = 43,
    OPT_XFERINFOFUNCTION = 20219,
    OPT_XFERINFODATA = 10057,
    OPT_NOBODY = 44,
    INFO_RESPONSE_CODE = 0x200002,
    INFO_EFFECTIVE_URL = 0x100001
  };
  p_curl_easy_setopt(curl, OPT_URL, s->url);
  p_curl_easy_setopt(curl, OPT_WRITEDATA, s);
  p_curl_easy_setopt(curl, OPT_WRITEFUNCTION, (curl_write_cb)mac_write_cb);
  p_curl_easy_setopt(curl, OPT_HEADERDATA, s);
  p_curl_easy_setopt(curl, OPT_HEADERFUNCTION, (curl_write_cb)mac_header_cb);
  p_curl_easy_setopt(curl, OPT_NOSIGNAL, 1L);
  p_curl_easy_setopt(curl, OPT_FOLLOWLOCATION, s->follow_redirects ? 1L : 0L);
  p_curl_easy_setopt(curl, OPT_MAXREDIRS, 5L);
  if (s->timeout_ms > 0) p_curl_easy_setopt(curl, OPT_TIMEOUT_MS, (long)s->timeout_ms);
  p_curl_easy_setopt(curl, OPT_NOPROGRESS, 0L);
  p_curl_easy_setopt(curl, OPT_XFERINFOFUNCTION, (curl_xferinfo_cb)mac_xfer_cb);
  p_curl_easy_setopt(curl, OPT_XFERINFODATA, s);

  if (strcasecmp(s->method, "HEAD") == 0) {
    p_curl_easy_setopt(curl, OPT_NOBODY, 1L);
  } else if (strcasecmp(s->method, "GET") != 0) {
    p_curl_easy_setopt(curl, OPT_CUSTOMREQUEST, s->method);
  }
  if (s->req_body && s->req_body_len > 0) {
    p_curl_easy_setopt(curl, OPT_POSTFIELDS, s->req_body);
    p_curl_easy_setopt(curl, OPT_POSTFIELDSIZE, (long)s->req_body_len);
  }
  struct curl_slist *hdrs = NULL;
  for (size_t i = 0; i < s->req_headers_count; i++) {
    size_t kl = strlen(s->req_headers[i].key), vl = strlen(s->req_headers[i].val);
    char *line = (char *)malloc(kl + vl + 3);
    if (line) {
      snprintf(line, kl + vl + 3, "%s: %s", s->req_headers[i].key, s->req_headers[i].val);
      hdrs = p_curl_slist_append(hdrs, line);
      free(line);
    }
  }
  if (hdrs) p_curl_easy_setopt(curl, OPT_HTTPHEADER, hdrs);

  CURLcode rc = p_curl_easy_perform(curl);
  if (rc == 0) {
    long code = 0;
    char *eff = NULL;
    p_curl_easy_getinfo(curl, INFO_RESPONSE_CODE, &code);
    p_curl_easy_getinfo(curl, INFO_EFFECTIVE_URL, &eff);
    s->ok = 1;
    s->status = (int)code;
    s->final_url = strdup(eff ? eff : s->url);
  } else {
    s->ok = 0;
    const char *es = p_curl_easy_strerror ? p_curl_easy_strerror(rc) : "curl error";
    s->error = strdup(s->aborted ? "aborted" : (es ? es : "curl error"));
  }
  if (hdrs) p_curl_slist_free_all(hdrs);
  p_curl_easy_cleanup(curl);
}
#else
typedef struct {
  int is_https;
  char host[256];
  char port[16];
  char path[2048];
} parsed_url_t;

static int parse_http_url(const char *url, parsed_url_t *u) {
  memset(u, 0, sizeof(*u));
  const char *p = url;
  if (strncasecmp(p, "https://", 8) == 0) {
    u->is_https = 1;
    p += 8;
    strcpy(u->port, "443");
  } else if (strncasecmp(p, "http://", 7) == 0) {
    u->is_https = 0;
    p += 7;
    strcpy(u->port, "80");
  } else {
    return 0;
  }
  const char *slash = strchr(p, '/');
  const char *qmark = strchr(p, '?');
  const char *host_end = slash;
  if (qmark && (!host_end || qmark < host_end)) host_end = qmark;
  size_t hostport_len = host_end ? (size_t)(host_end - p) : strlen(p);
  if (hostport_len == 0 || hostport_len >= sizeof(u->host)) return 0;

  if (p[0] == '[') {
    const char *rb = memchr(p, ']', hostport_len);
    if (!rb) return 0;
    size_t hl = (size_t)(rb - p - 1);
    if (hl >= sizeof(u->host)) return 0;
    memcpy(u->host, p + 1, hl);
    u->host[hl] = '\0';
    if (rb + 1 < p + hostport_len && rb[1] == ':') {
      size_t pl = (size_t)((p + hostport_len) - (rb + 2));
      if (pl > 0 && pl < sizeof(u->port)) {
        memcpy(u->port, rb + 2, pl);
        u->port[pl] = '\0';
      }
    }
  } else {
    const char *colon = memchr(p, ':', hostport_len);
    if (colon) {
      size_t hl = (size_t)(colon - p);
      memcpy(u->host, p, hl);
      u->host[hl] = '\0';
      size_t pl = hostport_len - hl - 1;
      if (pl > 0 && pl < sizeof(u->port)) {
        memcpy(u->port, colon + 1, pl);
        u->port[pl] = '\0';
      }
    } else {
      memcpy(u->host, p, hostport_len);
      u->host[hostport_len] = '\0';
    }
  }

  if (!host_end) {
    strcpy(u->path, "/");
  } else if (*host_end == '?') {
    snprintf(u->path, sizeof(u->path), "/%s", host_end);
  } else {
    snprintf(u->path, sizeof(u->path), "%s", host_end);
  }
  return 1;
}

static int64_t now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static int connect_with_timeout(const char *host, const char *port, int64_t deadline_ms,
                                volatile int *aborted) {
  struct addrinfo hints, *res = NULL;
  memset(&hints, 0, sizeof(hints));
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_family = AF_UNSPEC;
  if (getaddrinfo(host, port, &hints, &res) != 0 || !res) return -1;

  int fd = -1;
  for (struct addrinfo *ai = res; ai != NULL; ai = ai->ai_next) {
    if (*aborted) break;
    fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
    if (fd < 0) continue;
    http_set_nonblock(fd);
    int rc = connect(fd, ai->ai_addr, ai->ai_addrlen);
    if (rc == 0) break;
    if (errno == EINPROGRESS) {
      int64_t rem = deadline_ms - now_ms();
      if (rem < 1) rem = 1;
      struct pollfd pfd = {.fd = fd, .events = POLLOUT, .revents = 0};
      int pr = poll(&pfd, 1, (int)(rem > 30000 ? 30000 : rem));
      if (pr > 0) {
        int so_err = 0;
        socklen_t slen = sizeof(so_err);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &slen) == 0 && so_err == 0) {
          break;
        }
      }
    }
    close(fd);
    fd = -1;
  }
  freeaddrinfo(res);
  return fd;
}

static int io_write_all(int fd, SSL *ssl, const uint8_t *buf, size_t len,
                        int64_t deadline_ms, volatile int *aborted) {
  size_t off = 0;
  while (off < len) {
    if (*aborted) return 0;
    int64_t rem = deadline_ms - now_ms();
    if (rem <= 0) return 0;
    int n = ssl ? SSL_write(ssl, buf + off, (int)(len - off))
                : (int)write(fd, buf + off, len - off);
    if (n > 0) {
      off += (size_t)n;
      continue;
    }
    int want_read = 0;
    if (ssl) {
      int err = SSL_get_error(ssl, n);
      if (err == SSL_ERROR_WANT_READ) want_read = 1;
      else if (err != SSL_ERROR_WANT_WRITE) return 0;
    } else if (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
      return 0;
    }
    struct pollfd pfd = {.fd = fd, .events = want_read ? POLLIN : POLLOUT, .revents = 0};
    if (poll(&pfd, 1, (int)(rem > 1000 ? 1000 : rem)) < 0 && errno != EINTR) return 0;
  }
  return 1;
}

static ssize_t io_read_some(int fd, SSL *ssl, uint8_t *buf, size_t cap,
                            int64_t deadline_ms, volatile int *aborted) {
  while (1) {
    if (*aborted) return -2;
    int64_t rem = deadline_ms - now_ms();
    if (rem <= 0) return -3;
    int n = ssl ? SSL_read(ssl, buf, (int)cap) : (int)read(fd, buf, cap);
    if (n > 0) return n;
    if (n == 0) return 0;
    int want_write = 0;
    if (ssl) {
      int err = SSL_get_error(ssl, n);
      if (err == SSL_ERROR_ZERO_RETURN) return 0;
      if (err == SSL_ERROR_WANT_WRITE) want_write = 1;
      else if (err != SSL_ERROR_WANT_READ) return -1;
    } else if (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
      return -1;
    }
    struct pollfd pfd = {.fd = fd, .events = want_write ? POLLOUT : POLLIN, .revents = 0};
    int pr = poll(&pfd, 1, (int)(rem > 500 ? 500 : rem));
    if (pr < 0 && errno != EINTR) return -1;
  }
}

/* Returns 1 once the chunked body contains a complete terminal chunk. */
static int chunked_complete(const uint8_t *in, size_t len) {
  size_t pos = 0;
  while (pos < len) {
    size_t i = pos;
    while (i + 1 < len && !(in[i] == '\r' && in[i + 1] == '\n')) i++;
    if (i + 1 >= len) return 0;
    char hex[32];
    size_t ll = i - pos;
    if (ll >= sizeof(hex)) return 0;
    memcpy(hex, in + pos, ll);
    hex[ll] = '\0';
    char *semi = strchr(hex, ';');
    if (semi) *semi = '\0';
    unsigned long sz = strtoul(hex, NULL, 16);
    pos = i + 2;
    if (sz == 0) return 1;
    if (pos + sz > len) return 0;
    pos += sz;
    if (pos + 2 > len) return 0;
    if (in[pos] == '\r' && in[pos + 1] == '\n') pos += 2;
  }
  return 0;
}

/*
 * Decide whether the buffered HTTP response is already complete according to
 * its framing (Content-Length or chunked encoding). The read loop uses this to
 * stop as soon as the full response has arrived instead of waiting for EOF,
 * which some servers/OS combinations do not deliver promptly after close.
 */
static int response_complete(const http_buf_t *raw) {
  const char *he = NULL;
  for (size_t i = 0; i + 3 < raw->len; i++) {
    if (raw->data[i] == '\r' && raw->data[i + 1] == '\n' &&
        raw->data[i + 2] == '\r' && raw->data[i + 3] == '\n') {
      he = raw->data + i;
      break;
    }
  }
  if (!he) return 0;
  size_t hdr_len = (size_t)(he - raw->data) + 4;
  size_t body_len = raw->len - hdr_len;
  const uint8_t *body = (const uint8_t *)raw->data + hdr_len;
  int is_chunked = 0;
  size_t content_length = (size_t)-1;
  const char *line = raw->data;
  while (line < he) {
    const char *nl = strstr(line, "\r\n");
    if (!nl || nl > he) nl = he;
    const char *colon = memchr(line, ':', (size_t)(nl - line));
    if (colon) {
      size_t kl = (size_t)(colon - line);
      const char *v = colon + 1;
      size_t vl = (size_t)(nl - v);
      while (vl > 0 && (*v == ' ' || *v == '\t')) { v++; vl--; }
      if (kl == 17 && strncasecmp(line, "transfer-encoding", 17) == 0 &&
          vl >= 7 && strncasecmp(v, "chunked", 7) == 0) {
        is_chunked = 1;
      }
      if (kl == 14 && strncasecmp(line, "content-length", 14) == 0) {
        content_length = (size_t)strtoull(v, NULL, 10);
      }
    }
    line = nl + 2;
  }
  if (is_chunked) return chunked_complete(body, body_len);
  if (content_length != (size_t)-1) return body_len >= content_length;
  return 0;
}

static int decode_chunked(const uint8_t *in, size_t len, http_buf_t *out) {
  size_t pos = 0;
  while (pos < len) {
    const char *crlf = NULL;
    for (size_t i = pos; i + 1 < len; i++) {
      if (in[i] == '\r' && in[i + 1] == '\n') { crlf = (const char *)(in + i); break; }
    }
    if (!crlf) return 0;
    size_t line_len = (size_t)(crlf - (const char *)(in + pos));
    char hex[32];
    size_t hl = line_len < sizeof(hex) - 1 ? line_len : sizeof(hex) - 1;
    memcpy(hex, in + pos, hl);
    hex[hl] = '\0';
    char *semi = strchr(hex, ';');
    if (semi) *semi = '\0';
    unsigned long chunk_size = strtoul(hex, NULL, 16);
    pos += line_len + 2;
    if (chunk_size == 0) return 1;
    if (pos + chunk_size > len) return 0;
    if (out->len + chunk_size > HTTP_MAX_BODY_BYTES) return 0;
    if (!http_buf_append(out, in + pos, chunk_size)) return 0;
    pos += chunk_size;
    if (pos + 2 <= len && in[pos] == '\r' && in[pos + 1] == '\n') pos += 2;
  }
  return 1;
}

static void http_execute(http_slot_t *s) {
  int64_t deadline = now_ms() + (s->timeout_ms > 0 ? s->timeout_ms : 30000);
  char *cur_url = strdup(s->url);
  char *cur_method = strdup(s->method);
  const uint8_t *cur_body = s->req_body;
  size_t cur_body_len = s->req_body_len;

  for (int redir = 0; redir <= 5; redir++) {
    parsed_url_t u;
    if (!parse_http_url(cur_url, &u)) {
      s->ok = 0;
      s->error = strdup("invalid URL");
      break;
    }

    int fd = connect_with_timeout(u.host, u.port, deadline, &s->aborted);
    if (fd < 0) {
      s->ok = 0;
      s->error = strdup(s->aborted ? "aborted" : "connection failed");
      break;
    }

    SSL_CTX *ctx = NULL;
    SSL *ssl = NULL;
    if (u.is_https) {
      ctx = SSL_CTX_new(TLS_client_method());
      if (!ctx) {
        close(fd);
        s->ok = 0;
        s->error = strdup("SSL_CTX_new failed");
        break;
      }
      SSL_CTX_set_default_verify_paths(ctx);
      SSL_CTX_set_verify(ctx, SSL_VERIFY_PEER, NULL);
      ssl = SSL_new(ctx);
      if (!ssl) {
        SSL_CTX_free(ctx);
        close(fd);
        s->ok = 0;
        s->error = strdup("SSL_new failed");
        break;
      }
      SSL_set_fd(ssl, fd);
      SSL_set_tlsext_host_name(ssl, u.host);
      X509_VERIFY_PARAM *param = SSL_get0_param(ssl);
      X509_VERIFY_PARAM_set_hostflags(param, X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS);
      X509_VERIFY_PARAM_set1_host(param, u.host, 0);

      int hs_ok = 0;
      while (!s->aborted && now_ms() < deadline) {
        int r = SSL_connect(ssl);
        if (r == 1) { hs_ok = 1; break; }
        int err = SSL_get_error(ssl, r);
        if (err == SSL_ERROR_WANT_READ || err == SSL_ERROR_WANT_WRITE) {
          struct pollfd pfd = {.fd = fd, .events = err == SSL_ERROR_WANT_READ ? POLLIN : POLLOUT, .revents = 0};
          poll(&pfd, 1, 200);
          continue;
        }
        break;
      }
      if (!hs_ok) {
        SSL_free(ssl);
        SSL_CTX_free(ctx);
        close(fd);
        s->ok = 0;
        s->error = strdup(s->aborted ? "aborted" : "TLS handshake failed");
        break;
      }
    }

    http_buf_t req = {0};
    http_buf_append_str(&req, cur_method);
    http_buf_append_str(&req, " ");
    http_buf_append_str(&req, u.path);
    http_buf_append_str(&req, " HTTP/1.1\r\n");

    int has_host = 0, has_ua = 0, has_conn = 0, has_cl = 0;
    for (size_t i = 0; i < s->req_headers_count; i++) {
      if (strcasecmp(s->req_headers[i].key, "host") == 0) has_host = 1;
      if (strcasecmp(s->req_headers[i].key, "user-agent") == 0) has_ua = 1;
      if (strcasecmp(s->req_headers[i].key, "connection") == 0) has_conn = 1;
      if (strcasecmp(s->req_headers[i].key, "content-length") == 0) has_cl = 1;
      http_buf_append_str(&req, s->req_headers[i].key);
      http_buf_append_str(&req, ": ");
      http_buf_append_str(&req, s->req_headers[i].val);
      http_buf_append_str(&req, "\r\n");
    }
    if (!has_host) {
      http_buf_append_str(&req, "Host: ");
      http_buf_append_str(&req, u.host);
      if ((u.is_https && strcmp(u.port, "443") != 0) || (!u.is_https && strcmp(u.port, "80") != 0)) {
        http_buf_append_str(&req, ":");
        http_buf_append_str(&req, u.port);
      }
      http_buf_append_str(&req, "\r\n");
    }
    if (!has_ua) http_buf_append_str(&req, "User-Agent: emoon/1.0\r\n");
    if (!has_conn) http_buf_append_str(&req, "Connection: close\r\n");
    if (!has_cl && cur_body_len > 0) {
      char cl[64];
      snprintf(cl, sizeof(cl), "Content-Length: %zu\r\n", cur_body_len);
      http_buf_append_str(&req, cl);
    }
    http_buf_append_str(&req, "\r\n");
    if (cur_body && cur_body_len > 0) {
      http_buf_append(&req, cur_body, cur_body_len);
    }

    int sent = io_write_all(fd, ssl, (const uint8_t *)req.data, req.len, deadline, &s->aborted);
    free(req.data);
    if (!sent) {
      if (ssl) SSL_free(ssl);
      if (ctx) SSL_CTX_free(ctx);
      close(fd);
      s->ok = 0;
      s->error = strdup(s->aborted ? "aborted" : "request write failed");
      break;
    }

    http_buf_t raw = {0};
    uint8_t chunk[16384];
    int read_err = 0;
    int diag_http = getenv("EMOON_IPC_DIAGNOSTICS") != NULL && strcmp(getenv("EMOON_IPC_DIAGNOSTICS"), "1") == 0;
    while (1) {
      ssize_t n = io_read_some(fd, ssl, chunk, sizeof(chunk), deadline, &s->aborted);
      if (diag_http) fprintf(stderr, "emoon-http-client-read fd=%d n=%zd total=%zu\n", fd, n, raw.len);
      if (n == 0) break;
      if (n < 0) {
        read_err = (int)n;
        break;
      }
      if (raw.len + (size_t)n > HTTP_MAX_BODY_BYTES + 65536) {
        read_err = -4;
        break;
      }
      if (!http_buf_append(&raw, chunk, (size_t)n)) {
        read_err = -5;
        break;
      }
      if (response_complete(&raw)) break;
    }
    if (ssl) { SSL_shutdown(ssl); SSL_free(ssl); }
    if (ctx) SSL_CTX_free(ctx);
    close(fd);

    if (read_err != 0) {
      free(raw.data);
      s->ok = 0;
      s->error = strdup(read_err == -2 ? "aborted" : (read_err == -3 ? "timeout" : "read failed"));
      break;
    }

    const char *hdr_end = NULL;
    for (size_t i = 0; i + 3 < raw.len; i++) {
      if (raw.data[i] == '\r' && raw.data[i + 1] == '\n' &&
          raw.data[i + 2] == '\r' && raw.data[i + 3] == '\n') {
        hdr_end = raw.data + i;
        break;
      }
    }
    if (!hdr_end) {
      free(raw.data);
      s->ok = 0;
      s->error = strdup("malformed HTTP response");
      break;
    }

    free_http_kv_array(s->resp_headers, s->resp_headers_count);
    s->resp_headers = NULL;
    s->resp_headers_count = 0;
    s->resp_headers_cap = 0;
    free(s->status_text);
    s->status_text = NULL;
    free(s->resp_body.data);
    memset(&s->resp_body, 0, sizeof(s->resp_body));

    const char *line = raw.data;
    const char *first_crlf = strstr(line, "\r\n");
    int status_code = 0;
    if (first_crlf) {
      const char *sp = memchr(line, ' ', (size_t)(first_crlf - line));
      if (sp) {
        status_code = atoi(sp + 1);
        const char *sp2 = memchr(sp + 1, ' ', (size_t)(first_crlf - (sp + 1)));
        if (sp2) {
          size_t stl = (size_t)(first_crlf - (sp2 + 1));
          s->status_text = (char *)malloc(stl + 1);
          if (s->status_text) {
            memcpy(s->status_text, sp2 + 1, stl);
            s->status_text[stl] = '\0';
          }
        }
      }
      line = first_crlf + 2;
    }

    int is_chunked = 0;
    const char *location = NULL;
    while (line < hdr_end) {
      const char *nl = strstr(line, "\r\n");
      if (!nl || nl > hdr_end) nl = hdr_end;
      const char *colon = memchr(line, ':', (size_t)(nl - line));
      if (colon) {
        size_t kl = (size_t)(colon - line);
        const char *v = colon + 1;
        size_t vl = (size_t)(nl - v);
        while (vl > 0 && (*v == ' ' || *v == '\t')) { v++; vl--; }
        http_add_resp_header(s, line, kl, v, vl);
        if (kl == 17 && strncasecmp(line, "transfer-encoding", 17) == 0 &&
            vl >= 7 && strncasecmp(v, "chunked", 7) == 0) {
          is_chunked = 1;
        }
        if (kl == 8 && strncasecmp(line, "location", 8) == 0) {
          location = s->resp_headers[s->resp_headers_count - 1].val;
        }
      }
      line = nl + 2;
    }

    if (s->follow_redirects && location && redir < 5 &&
        (status_code == 301 || status_code == 302 || status_code == 303 ||
         status_code == 307 || status_code == 308)) {
      char *next_url = NULL;
      if (strncasecmp(location, "http://", 7) == 0 || strncasecmp(location, "https://", 8) == 0) {
        next_url = strdup(location);
      } else if (location[0] == '/') {
        size_t sz = strlen(u.host) + strlen(u.port) + strlen(location) + 16;
        next_url = (char *)malloc(sz);
        if (next_url) {
          snprintf(next_url, sz, "%s://%s:%s%s", u.is_https ? "https" : "http", u.host, u.port, location);
        }
      }
      free(raw.data);
      if (next_url) {
        free(cur_url);
        cur_url = next_url;
        if (status_code == 303 || ((status_code == 301 || status_code == 302) &&
                                   strcasecmp(cur_method, "POST") == 0)) {
          free(cur_method);
          cur_method = strdup("GET");
          cur_body = NULL;
          cur_body_len = 0;
        }
        continue;
      }
    }

    const uint8_t *body_ptr = (const uint8_t *)(hdr_end + 4);
    size_t body_len = raw.len - (size_t)(body_ptr - (const uint8_t *)raw.data);
    if (strcasecmp(cur_method, "HEAD") != 0 && body_len > 0) {
      if (is_chunked) {
        decode_chunked(body_ptr, body_len, &s->resp_body);
      } else {
        http_buf_append(&s->resp_body, body_ptr, body_len);
      }
    }
    free(raw.data);
    s->ok = 1;
    s->status = status_code;
    s->final_url = strdup(cur_url);
    break;
  }

  free(cur_url);
  free(cur_method);
}
#endif

static void *http_worker_main(void *arg) {
  http_slot_t *s = (http_slot_t *)arg;
  http_execute(s);
  pthread_mutex_lock(&g_http_mu);
  s->done = 1;
  pthread_mutex_unlock(&g_http_mu);
  emoon_ffi_http_wake_signal();
  return NULL;
}

int32_t emoon_ffi_http_start(moonbit_bytes_t method, int32_t method_len,
                             moonbit_bytes_t url, int32_t url_len,
                             moonbit_bytes_t headers_json, int32_t headers_json_len,
                             moonbit_bytes_t body, int32_t body_len,
                             int32_t timeout_ms, int32_t follow_redirects) {
  if (!url || url_len <= 0) return -1;
  emoon_ffi_http_wake_init();
  pthread_mutex_lock(&g_http_mu);
  int idx = -1;
  for (int i = 0; i < HTTP_MAX_SLOTS; i++) {
    if (!g_http_slots[i].in_use) { idx = i; break; }
  }
  if (idx < 0) {
    pthread_mutex_unlock(&g_http_mu);
    return -1;
  }
  http_slot_t *s = &g_http_slots[idx];
  memset(s, 0, sizeof(*s));
  s->in_use = 1;
  s->id = g_http_next_id++;
  if (g_http_next_id <= 0) g_http_next_id = 1;
  s->timeout_ms = timeout_ms > 0 ? timeout_ms : 30000;
  s->follow_redirects = follow_redirects ? 1 : 0;

  if (method && method_len > 0) {
    s->method = (char *)malloc((size_t)method_len + 1);
    memcpy(s->method, method, (size_t)method_len);
    s->method[method_len] = '\0';
  } else {
    s->method = strdup("GET");
  }
  s->url = (char *)malloc((size_t)url_len + 1);
  memcpy(s->url, url, (size_t)url_len);
  s->url[url_len] = '\0';

  if (headers_json && headers_json_len > 0) {
    s->req_headers = json_parse_kv_object((const char *)headers_json, (size_t)headers_json_len,
                                          &s->req_headers_count);
  }
  if (body && body_len > 0) {
    s->req_body = (uint8_t *)malloc((size_t)body_len);
    if (s->req_body) {
      memcpy(s->req_body, body, (size_t)body_len);
      s->req_body_len = (size_t)body_len;
    }
  }

  int id = s->id;
  pthread_t tid;
  pthread_attr_t attr;
  pthread_attr_init(&attr);
  pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
  int rc = pthread_create(&tid, &attr, http_worker_main, s);
  pthread_attr_destroy(&attr);
  if (rc != 0) {
    http_slot_free_contents(s);
    pthread_mutex_unlock(&g_http_mu);
    return -1;
  }
  pthread_mutex_unlock(&g_http_mu);
  return id;
}

moonbit_bytes_t emoon_ffi_http_poll(int32_t req_id) {
  pthread_mutex_lock(&g_http_mu);
  http_slot_t *s = NULL;
  for (int i = 0; i < HTTP_MAX_SLOTS; i++) {
    if (g_http_slots[i].in_use && g_http_slots[i].id == req_id) {
      s = &g_http_slots[i];
      break;
    }
  }
  if (!s) {
    pthread_mutex_unlock(&g_http_mu);
    return http_make_cstr("{\"done\":true,\"ok\":false,\"error\":\"unknown request id\"}");
  }
  if (!s->done) {
    pthread_mutex_unlock(&g_http_mu);
    return http_make_cstr("{\"done\":false}");
  }

  http_buf_t out = {0};
  if (s->ok) {
    char head[64];
    snprintf(head, sizeof(head), "{\"done\":true,\"ok\":true,\"status\":%d,\"statusText\":", s->status);
    http_buf_append_str(&out, head);
    const char *st = s->status_text ? s->status_text : "";
    http_buf_append_json_str(&out, st, strlen(st));
    http_buf_append_str(&out, ",\"url\":");
    const char *fu = s->final_url ? s->final_url : (s->url ? s->url : "");
    http_buf_append_json_str(&out, fu, strlen(fu));
    http_buf_append_str(&out, ",\"headers\":[");
    for (size_t i = 0; i < s->resp_headers_count; i++) {
      if (i > 0) http_buf_append_str(&out, ",");
      http_buf_append_str(&out, "[");
      http_buf_append_json_str(&out, s->resp_headers[i].key, strlen(s->resp_headers[i].key));
      http_buf_append_str(&out, ",");
      http_buf_append_json_str(&out, s->resp_headers[i].val, strlen(s->resp_headers[i].val));
      http_buf_append_str(&out, "]");
    }
    http_buf_append_str(&out, "],\"bodyB64\":\"");
    if (s->resp_body.len > 0) {
      http_buf_append_b64(&out, (const uint8_t *)s->resp_body.data, s->resp_body.len);
    }
    http_buf_append_str(&out, "\"}");
  } else {
    http_buf_append_str(&out, "{\"done\":true,\"ok\":false,\"error\":");
    const char *er = s->error ? s->error : "http error";
    http_buf_append_json_str(&out, er, strlen(er));
    http_buf_append_str(&out, "}");
  }

  http_slot_free_contents(s);
  pthread_mutex_unlock(&g_http_mu);
  moonbit_bytes_t res = http_make_bytes(out.data, out.len);
  free(out.data);
  return res;
}

int32_t emoon_ffi_http_abort(int32_t req_id) {
  pthread_mutex_lock(&g_http_mu);
  for (int i = 0; i < HTTP_MAX_SLOTS; i++) {
    if (g_http_slots[i].in_use && g_http_slots[i].id == req_id) {
      g_http_slots[i].aborted = 1;
      pthread_mutex_unlock(&g_http_mu);
      return 0;
    }
  }
  pthread_mutex_unlock(&g_http_mu);
  return -1;
}
