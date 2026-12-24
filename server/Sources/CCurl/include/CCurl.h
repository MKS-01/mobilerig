// gRPC, as far as the emulator needs it, over macOS's own libcurl: one request message and a reply or a
// stream of replies, on cleartext HTTP/2 to loopback. libcurl's options are varargs, so they are set in C.
#include <stddef.h>
#include <stdint.h>

typedef void (*mml_sink)(const uint8_t *bytes, size_t length, void *context);
/// True to give the call up.
typedef int (*mml_stop)(void *context);

/// A connection kept between calls, or NULL.
void *mml_grpc_open(void);
void mml_grpc_close(void *handle);

/// `message` is the framed request. Returns 0, a CURLcode, or 1000 + a grpc-status.
int mml_grpc_call(
    void *handle, const char *url, const char *authorization, const uint8_t *message, size_t length,
    long timeout_ms, mml_sink sink, mml_stop stop, void *context);
