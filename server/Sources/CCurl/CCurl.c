#include "CCurl.h"

#include <curl/curl.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

struct call {
    mobilerig_sink sink;
    mobilerig_stop stop;
    void *context;
    int status;
};

static size_t body(char *bytes, size_t size, size_t count, void *data) {
    struct call *call = data;
    if (call->sink) call->sink((const uint8_t *)bytes, size * count, call->context);
    return size * count;
}

/// grpc-status arrives in the trailers, which libcurl hands on as headers.
static size_t header(char *bytes, size_t size, size_t count, void *data) {
    struct call *call = data;
    size_t length = size * count;
    if (length > 12 && strncasecmp(bytes, "grpc-status:", 12) == 0) {
        int status = 0;
        for (size_t i = 12; i < length; i++)
            if (bytes[i] >= '0' && bytes[i] <= '9') status = status * 10 + bytes[i] - '0';
        call->status = status;
    }
    return length;
}

static int progress(void *data, curl_off_t a, curl_off_t b, curl_off_t c, curl_off_t d) {
    struct call *call = data;
    (void)a, (void)b, (void)c, (void)d;
    return call->stop && call->stop(call->context);
}

void *mobilerig_grpc_open(void) { return curl_easy_init(); }

void mobilerig_grpc_close(void *handle) {
    if (handle) curl_easy_cleanup(handle);
}

int mobilerig_grpc_call(
    void *handle, const char *url, const char *authorization, const uint8_t *message, size_t length,
    long timeout_ms, mobilerig_sink sink, mobilerig_stop stop, void *context) {
    CURL *curl = handle;
    if (!curl) return CURLE_FAILED_INIT;
    struct call call = {sink, stop, context, 0};
    struct curl_slist *headers = curl_slist_append(NULL, "content-type: application/grpc");
    headers = curl_slist_append(headers, "te: trailers");
    headers = curl_slist_append(headers, "expect:");
    headers = curl_slist_append(headers, authorization);

    curl_easy_reset(curl);  // keeps the connection
    curl_easy_setopt(curl, CURLOPT_URL, url);
    curl_easy_setopt(curl, CURLOPT_HTTP_VERSION, (long)CURL_HTTP_VERSION_2_PRIOR_KNOWLEDGE);
    // Loopback only: no proxy from the environment has any part in this.
    curl_easy_setopt(curl, CURLOPT_PROXY, "");
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headers);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, message);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE, (long)length);
    curl_easy_setopt(curl, CURLOPT_TIMEOUT_MS, timeout_ms);
    curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT_MS, 2000L);
    curl_easy_setopt(curl, CURLOPT_BUFFERSIZE, 512L * 1024);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, body);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &call);
    curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, header);
    curl_easy_setopt(curl, CURLOPT_HEADERDATA, &call);
    curl_easy_setopt(curl, CURLOPT_NOPROGRESS, 0L);
    curl_easy_setopt(curl, CURLOPT_XFERINFOFUNCTION, progress);
    curl_easy_setopt(curl, CURLOPT_XFERINFODATA, &call);

    CURLcode result = curl_easy_perform(curl);
    curl_slist_free_all(headers);
    if (result != CURLE_OK) return (int)result;
    return call.status ? 1000 + call.status : 0;
}
