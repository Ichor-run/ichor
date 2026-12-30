#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <curl/curl.h>

#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#else
#include <openssl/evp.h>
#include <openssl/pem.h>
#include <openssl/bio.h>
#include <openssl/rand.h>
#endif

static pthread_once_t g_curl_once = PTHREAD_ONCE_INIT;

static void init_curl_once(void) {
    curl_global_init(CURL_GLOBAL_DEFAULT);
}

typedef struct {
    uint8_t *data;
    size_t len;
    size_t cap;
    int oom;
} GrowBuf;

static size_t grow_write_cb(char *ptr, size_t size, size_t nmemb, void *userdata) {
    GrowBuf *b = (GrowBuf *)userdata;
    size_t total = size * nmemb;
    if (total == 0) return 0;
    if (b->oom) return 0;
    if (b->len + total > 32 * 1024 * 1024) {
        b->oom = 1;
        return 0;
    }
    if (b->len + total > b->cap) {
        size_t next_cap = b->cap ? b->cap * 2 : 4096;
        while (next_cap < b->len + total) next_cap *= 2;
        uint8_t *p = (uint8_t *)realloc(b->data, next_cap);
        if (!p) {
            b->oom = 1;
            return 0;
        }
        b->data = p;
        b->cap = next_cap;
    }
    memcpy(b->data + b->len, ptr, total);
    b->len += total;
    return total;
}

static char *dup_cstr(const uint8_t *p, size_t n) {
    char *s = (char *)malloc(n + 1);
    if (!s) return NULL;
    if (n > 0 && p) memcpy(s, p, n);
    s[n] = '\0';
    return s;
}

static size_t discard_response(char *data, size_t size, size_t count, void *ctx) {
    (void)data;
    (void)ctx;
    return size * count;
}

static CURLcode stream_file(CURL *curl, int upload, const uint8_t *file, size_t len, uint64_t *bytes) {
    if (!file || !len || memchr(file, 0, len)) return CURLE_BAD_FUNCTION_ARGUMENT;
    char *path = dup_cstr(file, len);
    if (!path) return CURLE_OUT_OF_MEMORY;
    FILE *fp = NULL;
    char *tmp = NULL;
    CURLcode rc = CURLE_WRITE_ERROR;
    if (upload) {
        rc = CURLE_READ_ERROR;
        fp = fopen(path, "rb");
        struct stat st;
        if (!fp || fstat(fileno(fp), &st) || !S_ISREG(st.st_mode)) goto cleanup;
        curl_easy_setopt(curl, CURLOPT_UPLOAD, 1L);
        curl_easy_setopt(curl, CURLOPT_READDATA, fp);
        curl_easy_setopt(curl, CURLOPT_INFILESIZE_LARGE, (curl_off_t)st.st_size);
        curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, discard_response);
    } else {
        tmp = malloc(len + sizeof(".part.XXXXXX"));
        if (!tmp) goto cleanup;
        memcpy(tmp, path, len);
        memcpy(tmp + len, ".part.XXXXXX", sizeof(".part.XXXXXX"));
        int fd = mkstemp(tmp);
        if (fd < 0) {
            free(tmp);
            tmp = NULL;
            goto cleanup;
        }
        fp = fdopen(fd, "wb");
        if (!fp) { close(fd); goto cleanup; }
        curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, NULL);
        curl_easy_setopt(curl, CURLOPT_WRITEDATA, fp);
    }
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, NULL);
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 0L);
    rc = curl_easy_perform(curl);
    if (rc == CURLE_OK) {
        curl_off_t count = 0;
        long status = 0;
        curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &status);
        curl_easy_getinfo(curl, upload ? CURLINFO_SIZE_UPLOAD_T : CURLINFO_SIZE_DOWNLOAD_T, &count);
        if (bytes) *bytes = (uint64_t)count;
        if (!upload) {
            int failed = fclose(fp);
            fp = NULL;
            if (failed || (status >= 200 && status < 300 && rename(tmp, path))) rc = CURLE_WRITE_ERROR;
        }
    }
cleanup:
    if (fp) fclose(fp);
    if (tmp) unlink(tmp);
    free(tmp);
    free(path);
    return rc;
}

int32_t ichor_http_request(
    const uint8_t *method_p, size_t method_n,
    const uint8_t *url_p, size_t url_n,
    const uint8_t *headers_p, size_t headers_n,
    const uint8_t *body_p, size_t body_n,
    uint64_t timeout_ms,
    uint8_t *out_body_p, size_t out_body_cap,
    uint64_t *out_body_len,
    uint8_t *out_hdr_p, size_t out_hdr_cap,
    uint64_t *out_hdr_len,
    uint32_t *out_status
) {
    pthread_once(&g_curl_once, init_curl_once);
    if (out_body_len) *out_body_len = 0;
    if (out_hdr_len) *out_hdr_len = 0;
    if (out_status) *out_status = 0;

    char *method = dup_cstr(method_p, method_n);
    char *url = dup_cstr(url_p, url_n);
    if (!method || !url) {
        free(method);
        free(url);
        return -1;
    }

    CURL *curl = curl_easy_init();
    if (!curl) {
        free(method);
        free(url);
        return -1;
    }

    struct curl_slist *hdr_list = NULL;
    if (headers_p && headers_n > 0) {
        size_t pos = 0;
        while (pos < headers_n) {
            size_t end = pos;
            while (end < headers_n && headers_p[end] != '\n') end++;
            size_t line_len = end - pos;
            if (line_len > 0 && headers_p[pos + line_len - 1] == '\r') line_len--;
            if (line_len > 0) {
                char *line = dup_cstr(headers_p + pos, line_len);
                if (line) {
                    hdr_list = curl_slist_append(hdr_list, line);
                    free(line);
                }
            }
            pos = end + 1;
        }
    }

    GrowBuf resp_body = {0};
    GrowBuf resp_hdrs = {0};

    curl_easy_setopt(curl, CURLOPT_URL, url);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, method);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(curl, CURLOPT_MAXREDIRS, 5L);
    curl_easy_setopt(curl, CURLOPT_TIMEOUT_MS, (long)(timeout_ms > 0 ? timeout_ms : 30000));
    curl_easy_setopt(curl, CURLOPT_USERAGENT, "ichor/0.1");
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, grow_write_cb);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &resp_body);
    curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, grow_write_cb);
    curl_easy_setopt(curl, CURLOPT_HEADERDATA, &resp_hdrs);

    if (hdr_list) {
        curl_easy_setopt(curl, CURLOPT_HTTPHEADER, hdr_list);
    }

    int file_mode = out_body_cap == 0 && (!strcmp(method, "FILE-PUT") || !strcmp(method, "FILE-GET"));
    if (!file_mode && body_n > 0 && body_p) {
        curl_easy_setopt(curl, CURLOPT_POSTFIELDS, (const char *)body_p);
        curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE_LARGE, (curl_off_t)body_n);
    } else if (strcmp(method, "POST") == 0 || strcmp(method, "PUT") == 0 || strcmp(method, "PATCH") == 0) {
        curl_easy_setopt(curl, CURLOPT_POSTFIELDS, "");
        curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE, 0L);
    }

    CURLcode res = file_mode ? stream_file(curl, !strcmp(method, "FILE-PUT"), body_p, body_n, out_body_len)
                             : curl_easy_perform(curl);
    long status_code = 0;
    if (res == CURLE_OK) {
        curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &status_code);
        if (out_status) *out_status = (uint32_t)status_code;
        if (!file_mode && out_body_len) *out_body_len = (uint64_t)resp_body.len;
        if (out_hdr_len) *out_hdr_len = (uint64_t)resp_hdrs.len;
        if (out_body_p && out_body_cap > 0 && resp_body.len > 0) {
            size_t copy_n = resp_body.len < out_body_cap ? resp_body.len : out_body_cap;
            memcpy(out_body_p, resp_body.data, copy_n);
        }
        if (out_hdr_p && out_hdr_cap > 0 && resp_hdrs.len > 0) {
            size_t copy_h = resp_hdrs.len < out_hdr_cap ? resp_hdrs.len : out_hdr_cap;
            memcpy(out_hdr_p, resp_hdrs.data, copy_h);
        }
    }

    int32_t rc = (res == CURLE_OK) ? 0 : -(int32_t)res;
    if (rc == 0 && resp_body.len > out_body_cap) {
        rc = -10002;
    }

    free(resp_body.data);
    free(resp_hdrs.data);
    if (hdr_list) curl_slist_free_all(hdr_list);
    curl_easy_cleanup(curl);
    free(method);
    free(url);
    return rc;
}

#ifdef __APPLE__

static SecKeyRef apple_import_pem_key(const uint8_t *pem_p, size_t pem_n) {
    CFDataRef pem_data = CFDataCreate(kCFAllocatorDefault, pem_p, (CFIndex)pem_n);
    if (!pem_data) return NULL;
    SecExternalFormat fmt = kSecFormatPEMSequence;
    SecExternalItemType item_type = kSecItemTypeUnknown;
    CFArrayRef items = NULL;
    OSStatus st = SecItemImport(pem_data, NULL, &fmt, &item_type, 0, NULL, NULL, &items);
    CFRelease(pem_data);
    if (st != errSecSuccess || !items || CFArrayGetCount(items) == 0) {
        if (items) CFRelease(items);
        return NULL;
    }
    SecKeyRef key = (SecKeyRef)CFArrayGetValueAtIndex(items, 0);
    if (key) CFRetain(key);
    CFRelease(items);
    return key;
}

int32_t ichor_rs256_sign(
    const uint8_t *pem_p, size_t pem_n,
    const uint8_t *msg_p, size_t msg_n,
    uint8_t *sig_p, size_t sig_cap,
    uint64_t *sig_len
) {
    if (sig_len) *sig_len = 0;
    if (!pem_p || pem_n == 0 || !sig_p || !sig_len) return -1;

    SecKeyRef priv = apple_import_pem_key(pem_p, pem_n);
    if (!priv) return -3;

    CFDataRef msg = CFDataCreate(kCFAllocatorDefault, msg_p, (CFIndex)msg_n);
    CFErrorRef err = NULL;
    CFDataRef sig = SecKeyCreateSignature(
        priv,
        kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256,
        msg,
        &err
    );
    CFRelease(msg);
    CFRelease(priv);
    if (err) CFRelease(err);
    if (!sig) return -5;

    CFIndex n = CFDataGetLength(sig);
    *sig_len = (uint64_t)n;
    int32_t rc = -6;
    if (n > 0 && (size_t)n <= sig_cap) {
        memcpy(sig_p, CFDataGetBytePtr(sig), (size_t)n);
        rc = 0;
    }
    CFRelease(sig);
    return rc;
}

int32_t ichor_rs256_verify(
    const uint8_t *pem_p, size_t pem_n,
    const uint8_t *msg_p, size_t msg_n,
    const uint8_t *sig_p, size_t sig_n
) {
    if (!pem_p || pem_n == 0 || !sig_p || sig_n == 0) return -1;
    SecKeyRef key = apple_import_pem_key(pem_p, pem_n);
    if (!key) return -3;

    SecKeyRef pub = SecKeyCopyPublicKey(key);
    SecKeyRef verify_key = pub ? pub : key;

    CFDataRef msg = CFDataCreate(kCFAllocatorDefault, msg_p, (CFIndex)msg_n);
    CFDataRef sig = CFDataCreate(kCFAllocatorDefault, sig_p, (CFIndex)sig_n);
    CFErrorRef err = NULL;
    Boolean ok = SecKeyVerifySignature(
        verify_key,
        kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256,
        msg,
        sig,
        &err
    );
    if (err) CFRelease(err);
    CFRelease(sig);
    CFRelease(msg);
    if (pub) CFRelease(pub);
    CFRelease(key);
    return ok ? 0 : -5;
}

int32_t ichor_rs256_generate_test_keypair(
    uint8_t *pem_p, size_t pem_cap,
    uint64_t *pem_len
) {
    if (pem_len) *pem_len = 0;
    if (!pem_p || pem_cap == 0 || !pem_len) return -1;

    int bits = 2048;
    CFNumberRef key_size = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &bits);
    const void *keys[2] = { kSecAttrKeyType, kSecAttrKeySizeInBits };
    const void *vals[2] = { kSecAttrKeyTypeRSA, key_size };
    CFDictionaryRef attrs = CFDictionaryCreate(
        kCFAllocatorDefault, keys, vals, 2,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks
    );
    CFRelease(key_size);

    CFErrorRef err = NULL;
    SecKeyRef priv = SecKeyCreateRandomKey(attrs, &err);
    CFRelease(attrs);
    if (err) CFRelease(err);
    if (!priv) return -2;

    CFDataRef pem_out = NULL;
    OSStatus st = SecItemExport(priv, kSecFormatPEMSequence, kSecItemPemArmour, NULL, &pem_out);
    CFRelease(priv);
    if (st != errSecSuccess || !pem_out) {
        if (pem_out) CFRelease(pem_out);
        return -4;
    }

    CFIndex n = CFDataGetLength(pem_out);
    int32_t rc = -6;
    if (n > 0 && (size_t)n <= pem_cap) {
        memcpy(pem_p, CFDataGetBytePtr(pem_out), (size_t)n);
        *pem_len = (uint64_t)n;
        rc = 0;
    }
    CFRelease(pem_out);
    return rc;
}

#else

int32_t ichor_rs256_sign(
    const uint8_t *pem_p, size_t pem_n,
    const uint8_t *msg_p, size_t msg_n,
    uint8_t *sig_p, size_t sig_cap,
    uint64_t *sig_len
) {
    if (sig_len) *sig_len = 0;
    if (!pem_p || pem_n == 0 || !sig_p || !sig_len) return -1;

    BIO *bio = BIO_new_mem_buf(pem_p, (int)pem_n);
    if (!bio) return -2;

    EVP_PKEY *pkey = PEM_read_bio_PrivateKey(bio, NULL, NULL, NULL);
    BIO_free(bio);
    if (!pkey) return -3;

    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    if (!ctx) {
        EVP_PKEY_free(pkey);
        return -4;
    }

    int32_t rc = -5;
    size_t req_len = 0;
    if (EVP_DigestSignInit(ctx, NULL, EVP_sha256(), NULL, pkey) == 1 &&
        EVP_DigestSign(ctx, NULL, &req_len, msg_p, msg_n) == 1) {
        *sig_len = (uint64_t)req_len;
        if (req_len <= sig_cap) {
            if (EVP_DigestSign(ctx, sig_p, &req_len, msg_p, msg_n) == 1) {
                *sig_len = (uint64_t)req_len;
                rc = 0;
            }
        } else {
            rc = -6;
        }
    }

    EVP_MD_CTX_free(ctx);
    EVP_PKEY_free(pkey);
    return rc;
}

int32_t ichor_rs256_verify(
    const uint8_t *pem_p, size_t pem_n,
    const uint8_t *msg_p, size_t msg_n,
    const uint8_t *sig_p, size_t sig_n
) {
    if (!pem_p || pem_n == 0 || !sig_p || sig_n == 0) return -1;
    BIO *bio = BIO_new_mem_buf(pem_p, (int)pem_n);
    if (!bio) return -2;

    EVP_PKEY *pkey = PEM_read_bio_PrivateKey(bio, NULL, NULL, NULL);
    if (!pkey) {
        BIO_free(bio);
        bio = BIO_new_mem_buf(pem_p, (int)pem_n);
        if (!bio) return -2;
        pkey = PEM_read_bio_PUBKEY(bio, NULL, NULL, NULL);
    }
    BIO_free(bio);
    if (!pkey) return -3;

    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    if (!ctx) {
        EVP_PKEY_free(pkey);
        return -4;
    }

    int ok = 0;
    if (EVP_DigestVerifyInit(ctx, NULL, EVP_sha256(), NULL, pkey) == 1) {
        ok = EVP_DigestVerify(ctx, sig_p, sig_n, msg_p, msg_n) == 1;
    }
    EVP_MD_CTX_free(ctx);
    EVP_PKEY_free(pkey);
    return ok ? 0 : -5;
}

int32_t ichor_rs256_generate_test_keypair(
    uint8_t *pem_p, size_t pem_cap,
    uint64_t *pem_len
) {
    if (pem_len) *pem_len = 0;
    if (!pem_p || pem_cap == 0 || !pem_len) return -1;

    EVP_PKEY *pkey = EVP_RSA_gen(2048);
    if (!pkey) return -2;

    BIO *bio = BIO_new(BIO_s_mem());
    if (!bio) {
        EVP_PKEY_free(pkey);
        return -3;
    }

    int32_t rc = -4;
    if (PEM_write_bio_PrivateKey(bio, pkey, NULL, NULL, 0, NULL, NULL) == 1) {
        char *data = NULL;
        long len = BIO_get_mem_data(bio, &data);
        if (len > 0 && (size_t)len <= pem_cap) {
            memcpy(pem_p, data, (size_t)len);
            *pem_len = (uint64_t)len;
            rc = 0;
        }
    }

    BIO_free(bio);
    EVP_PKEY_free(pkey);
    return rc;
}

#endif

static void encode_hex(uint8_t *out, const uint8_t *in, size_t n) {
    static const char digits[] = "0123456789abcdef";
    for (size_t i = 0; i < n; i++) {
        out[2*i] = digits[in[i] >> 4];
        out[2*i+1] = digits[in[i] & 15];
    }
}

int32_t ichor_random_hex(uint8_t *out, size_t len) {
    if (!len || len % 2 || len / 2 > INT_MAX) return -1;
    uint8_t *raw = out + len / 2;
#ifdef __APPLE__
    arc4random_buf(raw, len / 2);
#else
    if (RAND_bytes(raw, (int)(len / 2)) != 1) return -1;
#endif
    encode_hex(out, raw, len / 2);
    return 0;
}

static int32_t sha256(const uint8_t *data, size_t n, FILE *file, uint8_t *out, size_t cap) {
    uint8_t digest[32], chunk[65536];
    int ok = cap >= 64;
#ifdef __APPLE__
    CC_SHA256_CTX ctx;
    ok = ok && CC_SHA256_Init(&ctx);
#else
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    ok = ok && ctx && EVP_DigestInit_ex(ctx, EVP_sha256(), NULL);
#endif
    while (ok && (file || n)) {
        size_t len;
        if (file) {
            len = fread(chunk, 1, sizeof chunk, file);
            if (!len) {
                ok = !ferror(file);
                break;
            }
            data = chunk;
        } else {
            len = n > UINT_MAX ? UINT_MAX : n;
            n -= len;
        }
#ifdef __APPLE__
        ok = CC_SHA256_Update(&ctx, data, (CC_LONG)len);
#else
        ok = EVP_DigestUpdate(ctx, data, len);
#endif
        data += len;
    }
#ifdef __APPLE__
    ok = ok && CC_SHA256_Final(digest, &ctx);
#else
    ok = ok && EVP_DigestFinal_ex(ctx, digest, NULL);
    EVP_MD_CTX_free(ctx);
#endif
    if (!ok) return -1;
    encode_hex(out, digest, sizeof digest);
    return 0;
}

int32_t ichor_sha256_hex(const uint8_t *data, size_t n, uint8_t *out, size_t cap) {
    return sha256(data, n, NULL, out, cap);
}

static char *path_string(const uint8_t *p, size_t n) {
    return n && !memchr(p, 0, n) ? dup_cstr(p, n) : NULL;
}

int32_t ichor_sha256_file(const uint8_t *p, size_t n, uint8_t *out, size_t cap) {
    char *name = path_string(p, n);
    if (!name) return -1;
    FILE *f = fopen(name, "rb");
    free(name);
    if (!f) return -1;
    int rc = sha256(NULL, 0, f, out, cap);
    fclose(f);
    return rc;
}

static int append_bytes(GrowBuf *buf, const uint8_t *src, size_t n) {
    if (n > 64 * 1024 * 1024 - buf->len) return -EFBIG;
    if (buf->len + n > buf->cap) {
        size_t cap = buf->cap ? buf->cap : 16384;
        while (cap < buf->len + n) cap *= 2;
        uint8_t *p = realloc(buf->data, cap);
        if (!p) return -ENOMEM;
        buf->data = p;
        buf->cap = cap;
    }
    if (n) memcpy(buf->data + buf->len, src, n);
    buf->len += n;
    return 0;
}

void ichor_take_buffer(uint8_t *src, uint8_t *out, size_t n) {
    if (n) memcpy(out, src, n);
    free(src);
}

int32_t ichor_gunzip(const uint8_t *p, size_t n, uint8_t **out, uint64_t *len) {
    z_stream zs = {0};
    if (!n || n > UINT_MAX) return -EINVAL;
    zs.next_in = (Bytef *)p;
    zs.avail_in = (uInt)n;
    if (inflateInit2(&zs, 16 + MAX_WBITS) != Z_OK) return -ENOMEM;
    GrowBuf buf = {0};
    uint8_t chunk[32768];
    int rc;
    for (;;) {
        zs.next_out = chunk;
        zs.avail_out = sizeof chunk;
        int zrc = inflate(&zs, Z_NO_FLUSH);
        rc = append_bytes(&buf, chunk, sizeof chunk - zs.avail_out);
        if (rc || (zrc == Z_STREAM_END && !zs.avail_in)) break;
        if (zrc == Z_STREAM_END) zrc = inflateReset(&zs);
        if (zrc != Z_OK) {
            rc = -EINVAL;
            break;
        }
    }
    inflateEnd(&zs);
    if (rc) free(buf.data);
    else {
        *out = buf.data;
        *len = buf.len;
    }
    return rc;
}

static char **split_args(char *buf, size_t n) {
    size_t count = 0;
    for (size_t i = 0; i < n; i++) if (!buf[i]) count++;
    char **v = calloc(count + 3, sizeof *v);
    if (!v) return NULL;
    size_t j = 0;
    for (size_t i = 0; i < n; i += strlen(buf + i) + 1) v[j++] = buf + i;
    return v;
}

static void close_fd(int *fd) {
    if (*fd >= 0) close(*fd);
    *fd = -1;
}

static int make_channel(int pair[2], int input) {
#ifdef __APPLE__
    int rc = input ? socketpair(AF_UNIX, SOCK_STREAM, 0, pair) : pipe(pair);
    if (rc) return -errno;
    int on = 1;
    if (input && setsockopt(pair[1], SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on)) return -errno;
    for (int i = 0; i < 2; i++) if (fcntl(pair[i], F_SETFD, FD_CLOEXEC)) return -errno;
#else
    int rc = input ? socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, pair) : pipe2(pair, O_CLOEXEC);
    if (rc) return -errno;
#endif
    if (input && fcntl(pair[1], F_SETFL, O_NONBLOCK)) return -errno;
    return 0;
}

static int pump_io(int *in, int *out, int *err, const uint8_t *bytes, size_t n, GrowBuf *result) {
    uint8_t chunk[32768];
    int *fds[] = {out, err, in};
    for (;;) {
        if (!n) close_fd(in);
        if (*in < 0 && *out < 0 && *err < 0) return 0;
        struct pollfd p[] = {{*out, POLLIN, 0}, {*err, POLLIN, 0}, {*in, POLLOUT, 0}};
        if (poll(p, 3, -1) < 0) {
            if (errno == EINTR) continue;
            return -errno;
        }
        for (int i = 0; i < 3; i++) {
            if (!p[i].revents) continue;
            ssize_t r;
            if (i == 2) {
                r = send(*in, bytes, n > 16384 ? 16384 : n, MSG_NOSIGNAL);
                if (r > 0) {
                    n -= (size_t)r;
                    bytes += r;
                } else if (r < 0 && (errno == EPIPE || errno == ECONNRESET)) r = 0;
            } else {
                r = read(p[i].fd, chunk, sizeof chunk);
                if (r > 0) {
                    int rc = append_bytes(&result[i], chunk, (size_t)r);
                    if (rc) return rc;
                }
            }
            if (!r) close_fd(fds[i]);
            else if (r < 0 && errno != EINTR && errno != EAGAIN) return -errno;
        }
    }
}

static int run_child(char **argv, char **env, const char *cwd, const char *input_file,
                     const char *output_file, const uint8_t *bytes, size_t n,
                     GrowBuf *result, int32_t *code) {
    int in[2] = {-1,-1}, out[2] = {-1,-1}, err[2] = {-1,-1};
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attr;
    int rc = posix_spawn_file_actions_init(&actions);
    if (rc) return -rc;
    rc = posix_spawnattr_init(&attr);
    if (rc) {
        posix_spawn_file_actions_destroy(&actions);
        return -rc;
    }
#ifdef __APPLE__
    rc = posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
#endif
    if (!rc && input_file) {
        rc = posix_spawn_file_actions_addopen(&actions, 0, input_file, O_RDONLY, 0);
        if (!rc) rc = posix_spawn_file_actions_addopen(&actions, 1, output_file,
                                                       O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600);
    } else if (!rc) {
        rc = make_channel(in, 1);
        if (!rc) rc = make_channel(out, 0);
        if (!rc) rc = posix_spawn_file_actions_adddup2(&actions, in[0], 0);
        if (!rc) rc = posix_spawn_file_actions_adddup2(&actions, out[1], 1);
    }
    if (!rc) rc = make_channel(err, 0);
    if (!rc) rc = posix_spawn_file_actions_adddup2(&actions, err[1], 2);
#if defined(__APPLE__) && __ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__ >= 260000
    if (!rc && cwd) rc = posix_spawn_file_actions_addchdir(&actions, cwd);
#else
    if (!rc && cwd) rc = posix_spawn_file_actions_addchdir_np(&actions, cwd);
#endif
    pid_t pid;
    if (!rc) rc = posix_spawnp(&pid, argv[0], &actions, &attr, argv, env);
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    close_fd(&in[0]);
    close_fd(&out[1]);
    close_fd(&err[1]);
    int spawned = rc == 0;
    if (spawned) rc = pump_io(&in[1], &out[0], &err[0], bytes, n, result);
    close_fd(&in[1]);
    close_fd(&out[0]);
    close_fd(&err[0]);
    if (!spawned) return rc > 0 ? -rc : rc;
    if (rc) kill(pid, SIGKILL);
    int state;
    while (waitpid(pid, &state, 0) < 0) if (errno != EINTR) return -errno;
    *code = WIFEXITED(state) ? WEXITSTATUS(state) : 128 + WTERMSIG(state);
    return rc;
}

static int execute(const uint8_t *args, size_t an, const uint8_t *vars, size_t vn,
                   const uint8_t *dir, size_t dn, const uint8_t *data, size_t n,
                   const char *input_file, const char *output_file,
                   uint8_t **out, uint64_t *outlen, uint8_t **err, uint64_t *errlen, int32_t *code) {
    char *a = dup_cstr(args, an), *e = dup_cstr(vars, vn), *cwd = path_string(dir, dn);
    char **argv = a ? split_args(a, an) : NULL, **env = e ? split_args(e, vn) : NULL;
    char *search = NULL;
    int rc = -EINVAL;
    if (argv && argv[0] && argv[0][0] && env && (!dn || cwd)) {
        size_t i = 0;
        int has_path = 0;
        while (env[i]) {
            if (!strncmp(env[i], "PATH=", 5)) has_path = 1;
            i++;
        }
        const char *base = getenv("PATH");
        if (!has_path && asprintf(&search, "PATH=%s", base ? base : "/usr/bin:/bin") < 0) {
            rc = -ENOMEM;
        } else {
            if (!has_path) env[i] = search;
            GrowBuf result[2] = {0};
            rc = run_child(argv, env, cwd, input_file, output_file, data, n, result, code);
            if (rc) {
                free(result[0].data);
                free(result[1].data);
            } else {
                if (out) {
                    *out = result[0].data;
                    *outlen = result[0].len;
                }
                *err = result[1].data;
                *errlen = result[1].len;
            }
        }
    }
    free(search);
    free(argv);
    free(env);
    free(a);
    free(e);
    free(cwd);
    return rc;
}

int32_t ichor_exec_pipe(const uint8_t *args, size_t an, const uint8_t *vars, size_t vn,
                        const uint8_t *dir, size_t dn, const uint8_t *data, size_t n,
                        uint8_t **out, uint64_t *outlen, uint8_t **err, uint64_t *errlen, int32_t *code) {
    return execute(args, an, vars, vn, dir, dn, data, n, NULL, NULL, out, outlen, err, errlen, code);
}

int32_t ichor_exec_pipe_files(const uint8_t *args, size_t an, const uint8_t *vars, size_t vn,
                              const uint8_t *dir, size_t dn, const uint8_t *input, size_t in,
                              const uint8_t *output, size_t on, uint8_t **err, uint64_t *errlen, int32_t *code) {
    char *src = path_string(input, in), *dst = path_string(output, on);
    int rc = -EINVAL;
    if (src && dst && strcmp(src, dst)) {
        rc = execute(args, an, vars, vn, dir, dn, NULL, 0, src, dst, NULL, NULL, err, errlen, code);
    }
    free(src);
    free(dst);
    return rc;
}
