#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <string.h>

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
extern AIBinder *AIBinder_new(const AIBinder_Class *clazz, void *args);
extern binder_status_t AIBinder_prepareTransaction(AIBinder *binder, AParcel **in);
extern binder_status_t AParcel_writeInt32(AParcel *parcel, int32_t value);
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
extern void AStatus_delete(AStatus *status);
extern void AParcel_delete(AParcel *parcel);
extern void AIBinder_decStrong(AIBinder *binder);

#define SVC "com.google.android.moseyservice.IMoseyService/default"
#define DESC "com.google.android.moseyservice.IMoseyService"
static AIBinder_Class *g_clazz;
#define DESC_PIXEL "com.google.pixel.moseyservice.IMoseyService"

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
		AStatus_delete(s);
	}
	fprintf(stderr, "status_header=%d exception=%d\n", st, ex);
	return ex == EX_NONE ? 0 : 1;
}

static int version(AIBinder *b)
{
	AParcel *in = NULL, *out = NULL;
	binder_status_t st = AIBinder_prepareTransaction(b, &in);
	fprintf(stderr, "prepare=%d\n", st);
	if (st != STATUS_OK)
		return 1;
	st = AIBinder_transact(b, 0xFFFFFF, &in, &out, 0);
	fprintf(stderr, "transact=%d\n", st);
	if (st != STATUS_OK)
		return 1;
	if (report_status(out))
		return 1;
	int32_t v = -1;
	st = AParcel_readInt32(out, &v);
	fprintf(stderr, "read=%d\n", st);
	printf("version=%d\n", v);
	AParcel_delete(in);
	AParcel_delete(out);
	return 0;
}

static int start(AIBinder *b)
{
	AParcel *in = NULL, *out = NULL;
	binder_status_t st = AIBinder_prepareTransaction(b, &in);
	fprintf(stderr, "prepare=%d\n", st);
	if (st != STATUS_OK)
		return 1;
	AParcel_writeInt32(in, 1); /* dfm.aQ() present/stable flag */
	int32_t p = AParcel_getDataPosition(in);
	AParcel_writeInt32(in, 0);
	int32_t empty[1] = {0};
	AParcel_writeInt32Array(in, empty, 0);
	AIBinder *cb = AIBinder_new(g_clazz, NULL);
	AParcel_writeStrongBinder(in, cb);
	AParcel_writeInt32(in, 0x7fffffff);
	AParcel_writeByteArray(in, NULL, 0);
	int32_t e = AParcel_getDataPosition(in);
	AParcel_setDataPosition(in, p);
	AParcel_writeInt32(in, e - p);
	AParcel_setDataPosition(in, e);
	st = AIBinder_transact(b, 1, &in, &out, 0);
	fprintf(stderr, "start transact=%d\n", st);
	if (cb)
		AIBinder_decStrong(cb);
	if (st != STATUS_OK)
		return 1;
	if (report_status(out))
		return 1;
	printf("start ok\n");
	AParcel_delete(in);
	AParcel_delete(out);
	return 0;
}

int main(int argc, char **argv)
{
	const char *m = argc > 1 ? argv[1] : "version";
	AIBinder *b = AServiceManager_getService(SVC);
	if (!b) {
		fprintf(stderr, "no service %s\n", SVC);
		return 2;
	}
	AIBinder_Class *clazz = AIBinder_Class_define(DESC, dummy_onCreate, dummy_onDestroy, dummy_onTransact);
	g_clazz = clazz;
	bool assoc = clazz ? AIBinder_associateClass(b, clazz) : false;
	fprintf(stderr, "class=%p associate=%d\n", (void *)clazz, assoc ? 1 : 0);
	if (!assoc) {
		clazz = AIBinder_Class_define(DESC_PIXEL, dummy_onCreate, dummy_onDestroy, dummy_onTransact);
		assoc = clazz ? AIBinder_associateClass(b, clazz) : false;
		fprintf(stderr, "pixel class=%p associate=%d\n", (void *)clazz, assoc ? 1 : 0);
	}
	if (!assoc)
		return 3;
	int rc = strcmp(m, "start") == 0 ? start(b) : version(b);
	AIBinder_decStrong(b);
	return rc;
}
