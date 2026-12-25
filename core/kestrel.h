// The few functions through which the Swift side reaches the Rust core. See lib.rs.
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct JarvisBrain JarvisBrain;

char *_Nullable kestrel_call(const uint8_t *_Nullable data, size_t length);
void kestrel_free(char *_Nullable text);

JarvisBrain *_Nonnull kestrel_brain_new(const uint8_t *_Nullable data, size_t length, double timeout);
void kestrel_brain_free(JarvisBrain *_Nullable brain);
void kestrel_brain_ask(const JarvisBrain *_Nonnull brain, const uint8_t *_Nullable data, size_t length, const uint8_t *_Nullable jpeg, size_t jpeg_length,
                       void *_Nonnull context, void (*_Nonnull done)(void *_Nonnull context, const char *_Nonnull json));
void kestrel_brain_warm(const JarvisBrain *_Nonnull brain, const uint8_t *_Nullable data, size_t length);
void kestrel_brain_stop(const JarvisBrain *_Nonnull brain, bool forget);
