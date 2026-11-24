/*
 * moseyctl - drive com.google.android.moseyservice.IMoseyService from native code.
 *
 * app_process is unusable on this build, so this links libbinder_ndk directly.
 *
 *   moseyctl version
 *   moseyctl start <channels_csv> [d_hex|-|@file] [hold_secs]
 *
 * The `start` payload is Samsung's `bul` parcelable (MoseyApp classes bmc/buj/bul):
 *   writeInt(1)                       // dfm.aQ() presence flag
 *   writeInt(len)                     // bul's own size prefix
 *   writeIntArray(a)                  // AWDL channel list    (bul.a)
 *   writeStrongBinder(b)              // caller binder, used only for death notification
 *   writeInt(c)                       // Integer.MAX_VALUE    (bul.c)
 *   writeByteArray(d)                 // bix protobuf config  (bul.d)
 *
 * The daemon validates "channel list cannot be empty" and logs
 * "Starting radio with channels [" once it accepts the request.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <string.h>
#include <unistd.h>

typedef int32_t binder_status_t;
typedef int32_t transaction_code_t;
typedef int32_t binder_flags_t;
typedef struct AIBinder AIBinder;
typedef struct AIBinder_Class AIBinder_Class;
typedef struct AParcel AParcel;
typedef struct AStatus AStatus;

#define STATUS_OK 0
#define EX_NONE 0

typedef void *(*onCreate_t)(void *);
typedef void (*onDestroy_t)(void *);
typedef binder_status_t (*onTransact_t)(AIBinder *, transaction_code_t, const AParcel *, AParcel *);

extern AIBinder *AServiceManager_getService(const char *instance);
extern AIBinder_Class *AIBinder_Class_define(const char *descriptor, onCreate_t onCreate,
					     onDestroy_t onDestroy, onTransact_t onTransact);
extern bool AIBinder_associateClass(AIBinder *binder, AIBinder_Class *clazz);
extern AIBinder_Class *AIBinder_getClass(AIBinder *binder);
extern const char *AIBinder_Class_getDescriptor(const AIBinder_Class *clazz);
extern AIBinder *AIBinder_new(const AIBinder_Class *clazz, void *args);
extern binder_status_t AIBinder_prepareTransaction(AIBinder *binder, AParcel **in);
extern binder_status_t AParcel_writeInt32(AParcel *parcel, int32_t value);
extern binder_status_t AParcel_writeString(AParcel *parcel, const char *string, int32_t length);
extern binder_status_t AParcel_writeInt32Array(AParcel *parcel, const int32_t *array, int32_t length);
extern binder_status_t AParcel_writeByteArray(AParcel *parcel, const int8_t *array, int32_t length);
extern binder_status_t AParcel_writeStrongBinder(AParcel *parcel, AIBinder *binder);
extern int32_t AParcel_getDataPosition(const AParcel *parcel);
extern binder_status_t AParcel_setDataPosition(AParcel *parcel, int32_t position);
extern binder_status_t AParcel_readInt32(const AParcel *parcel, int32_t *value);
extern binder_status_t AIBinder_transact(AIBinder *binder, transaction_code_t code,
					 AParcel **in, AParcel **out, binder_flags_t flags);
extern binder_status_t AParcel_readStatusHeader(const AParcel *parcel, AStatus **status);
extern int32_t AStatus_getExceptionCode(const AStatus *status);
extern binder_status_t AStatus_getMessage(const AStatus *status, const char **outMessage,
					  int32_t *outLength);
extern void AStatus_delete(AStatus *status);
extern void AParcel_delete(AParcel *parcel);
extern void AIBinder_decStrong(AIBinder *binder);

#define SVC "com.google.android.moseyservice.IMoseyService/default"
#define DESC "com.google.android.moseyservice.IMoseyService"
#define DESC_PIXEL "com.google.pixel.moseyservice.IMoseyService"

static AIBinder_Class *g_clazz;

static void *dummy_onCreate(void *args) { (void)args; return NULL; }
static void dummy_onDestroy(void *userData) { (void)userData; }

static binder_status_t dummy_onTransact(AIBinder *b, transaction_code_t code,
				       const AParcel *in, AParcel *out)
{
	(void)b; (void)code; (void)in; (void)out;
	return -74; /* unknown transaction */
}

static int report_status(AParcel *out)
{
	AStatus *s = NULL;
	binder_status_t st = AParcel_readStatusHeader(out, &s);
	int32_t ex = -1;
	if (s) {
		ex = AStatus_getExceptionCode(s);
		const char *msg = NULL;
		int32_t len = 0;
		if (AStatus_getMessage(s, &msg, &len) == STATUS_OK && msg)
			fprintf(stderr, "status message: %.*s\n", len, msg);
		AStatus_delete(s);
	}
	fprintf(stderr, "status_header=%d exception=%d\n", st, ex);
	return ex == EX_NONE ? 0 : 1;
}

static int version(AIBinder *b)
{
	AParcel *in = NULL, *out = NULL;
	binder_status_t st = AIBinder_prepareTransaction(b, &in);
	if (st != STATUS_OK)
		return 1;
	st = AIBinder_transact(b, 0xFFFFFF, &in, &out, 0);
	if (st != STATUS_OK) {
		fprintf(stderr, "transact=%d\n", st);
		return 1;
	}
	int rc = report_status(out);
	if (rc) { AParcel_delete(in); AParcel_delete(out); return rc; }
	int32_t v = -1;
	AParcel_readInt32(out, &v);
	printf("version=%d\n", v);
	AParcel_delete(in);
	AParcel_delete(out);
	return 0;
}

/* "6,44,149" -> int32[] ; returns count, or -1 */
static int parse_channels(const char *s, int32_t **out)
{
	if (!s || !*s)
		return -1;
	int n = 1;
	for (const char *p = s; *p; p++)
		if (*p == ',') n++;
	int32_t *a = calloc(n, sizeof(int32_t));
	int i = 0;
	const char *p = s;
	while (*p) {
		char *end = NULL;
		long v = strtol(p, &end, 10);
		if (end == p)
			break;
		a[i++] = (int32_t)v;
		p = end;
		if (*p == ',') p++;
	}
	*out = a;
	return i;
}

static int hexval(int c)
{
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	return -1;
}

static int8_t *parse_d(const char *arg, int32_t *len)
{
	*len = 0;
	if (!arg || strcmp(arg, "-") == 0)
		return NULL;
	if (arg[0] == '@') {
		FILE *f = fopen(arg + 1, "rb");
		if (!f) { perror("open d file"); return NULL; }
		fseek(f, 0, SEEK_END);
		long n = ftell(f);
		fseek(f, 0, SEEK_SET);
		int8_t *buf = malloc(n ? n : 1);
		if (n > 0 && fread(buf, 1, n, f) != (size_t)n) { fclose(f); free(buf); return NULL; }
		fclose(f);
		*len = (int32_t)n;
		return buf;
	}
	size_t sl = strlen(arg);
	if (sl % 2) { fprintf(stderr, "d hex must be even length\n"); return NULL; }
	int8_t *buf = malloc(sl / 2 + 1);
	int32_t n = 0;
	for (size_t i = 0; i + 1 < sl; i += 2) {
		int hi = hexval(arg[i]), lo = hexval(arg[i + 1]);
		if (hi < 0 || lo < 0) { fprintf(stderr, "bad hex\n"); free(buf); return NULL; }
		buf[n++] = (int8_t)((hi << 4) | lo);
	}
	*len = n;
	return buf;
}

/* update(cc, config) -> transaction 3; bun parcelable {String a, byte[] b}. The
 * daemon caches the country code and applies it on the next start/stop; the
 * driver's wondertap_init() requires WONDERTAP_CACHE_COUNTRY_CODE_SET. */
static int update(AIBinder *b, const char *cc, const char *darg)
{
	int32_t dlen = 0;
	int8_t *d = parse_d(darg, &dlen);
	AParcel *in = NULL, *out = NULL;
	binder_status_t st = AIBinder_prepareTransaction(b, &in);
	if (st != STATUS_OK)
		return 1;
	AParcel_writeInt32(in, 1);
	int32_t p = AParcel_getDataPosition(in);
	AParcel_writeInt32(in, 0);
	AParcel_writeString(in, cc, (int32_t)strlen(cc));
	AParcel_writeByteArray(in, d, dlen);
	int32_t e = AParcel_getDataPosition(in);
	AParcel_setDataPosition(in, p);
	AParcel_writeInt32(in, e - p);
	AParcel_setDataPosition(in, e);

	fprintf(stderr, "update cc=%s d=%d bytes\n", cc, dlen);
	st = AIBinder_transact(b, 3, &in, &out, 0);
	free(d);
	fprintf(stderr, "update transact=%d\n", st);
	if (st != STATUS_OK)
		return 1;
	int rc = report_status(out);
	AParcel_delete(in);
	AParcel_delete(out);
	printf(rc ? "update failed\n" : "update ok\n");
	return rc;
}

static int start(AIBinder *b, const char *chans, const char *darg, int hold)
{
	int32_t *channels = NULL;
	int nch = parse_channels(chans, &channels);
	if (nch <= 0) {
		fprintf(stderr, "need a non-empty channel list\n");
		return 2;
	}
	int32_t dlen = 0;
	int8_t *d = parse_d(darg, &dlen);

	AParcel *in = NULL, *out = NULL;
	binder_status_t st = AIBinder_prepareTransaction(b, &in);
	if (st != STATUS_OK)
		return 1;
	AParcel_writeInt32(in, 1);              /* presence */
	int32_t p = AParcel_getDataPosition(in);
	AParcel_writeInt32(in, 0);              /* size placeholder */
	AParcel_writeInt32Array(in, channels, nch);
	AIBinder *cb = AIBinder_new(g_clazz, NULL);
	AParcel_writeStrongBinder(in, cb);
	AParcel_writeInt32(in, 0x7fffffff);
	AParcel_writeByteArray(in, d, dlen);
	int32_t e = AParcel_getDataPosition(in);
	AParcel_setDataPosition(in, p);
	AParcel_writeInt32(in, e - p);
	AParcel_setDataPosition(in, e);

	fprintf(stderr, "start channels=%s (%d) d=%d bytes cb=%p\n", chans, nch, dlen, (void *)cb);
	st = AIBinder_transact(b, 1, &in, &out, 0);
	fprintf(stderr, "start transact=%d\n", st);
	free(channels);
	free(d);
	if (st != STATUS_OK) {
		if (cb) AIBinder_decStrong(cb);
		return 1;
	}
	int rc = report_status(out);
	AParcel_delete(in);
	AParcel_delete(out);
	if (rc)
		printf("start failed\n");
	else {
		printf("start ok\n");
		if (hold > 0) {
			/* keep the caller binder alive: the daemon ties the session to its death */
			printf("holding %d s\n", hold);
			sleep(hold);
		}
	}
	if (cb) AIBinder_decStrong(cb);   /* triggers "Mosey caller is dead" if held process ends */
	return rc;
}

int main(int argc, char **argv)
{
	const char *m = argc > 1 ? argv[1] : "version";
	AIBinder *b = AServiceManager_getService(SVC);
	if (!b) {
		fprintf(stderr, "no service %s\n", SVC);
		return 2;
	}
	/* The remote service needs a class associated with its exact descriptor
	 * before a transaction is allowed (libbinder_ndk enforces this). */
	AIBinder_Class *existing = AIBinder_getClass(b);
	const char *desc = existing ? AIBinder_Class_getDescriptor(existing) : DESC;
	fprintf(stderr, "existing class=%p desc=%s\n", (void *)existing, desc ? desc : "(null)");
	if (!desc)
		desc = DESC;
	g_clazz = AIBinder_Class_define(desc, dummy_onCreate, dummy_onDestroy, dummy_onTransact);
	bool ok = g_clazz && AIBinder_associateClass(b, g_clazz);
	fprintf(stderr, "associate(%s)=%d\n", desc, ok ? 1 : 0);
	if (!ok) {
		g_clazz = AIBinder_Class_define(DESC_PIXEL, dummy_onCreate, dummy_onDestroy,
						dummy_onTransact);
		ok = g_clazz && AIBinder_associateClass(b, g_clazz);
		fprintf(stderr, "associate(pixel)=%d\n", ok ? 1 : 0);
	}
	if (!ok) {
		fprintf(stderr, "could not associate a class\n");
		return 3;
	}
	int rc;
	if (strcmp(m, "start") == 0)
		rc = start(b, argc > 2 ? argv[2] : "6,44,149",
			   argc > 3 ? argv[3] : "-", argc > 4 ? atoi(argv[4]) : 0);
	else if (strcmp(m, "update") == 0)
		rc = update(b, argc > 2 ? argv[2] : "US", argc > 3 ? argv[3] : "-");
	else if (strcmp(m, "run") == 0) {
		/* update then start in one process: cc must be cached before if_up */
		rc = update(b, argc > 2 ? argv[2] : "US", "-");
		if (!rc)
			rc = start(b, argc > 3 ? argv[3] : "6,44,149",
				   argc > 4 ? argv[4] : "-", argc > 5 ? atoi(argv[5]) : 0);
	} else
		rc = version(b);
	AIBinder_decStrong(b);
	return rc;
}
