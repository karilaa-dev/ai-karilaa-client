// The Linux test host renders the same Blood scenes without opening macOS
// dialogs, writing user defaults, or requesting microphone permission.
#include <stdint.h>
#include <stddef.h>
uint64_t chat_native_preferences(void) { return 1; }
void chat_native_save(uint64_t bits) { (void)bits; }
void chat_native_activate(void) {}
uint64_t chat_native_select(unsigned char *out, size_t cap) { (void)out; (void)cap; return 0; }
uint64_t chat_native_record(uint64_t action) { (void)action; return 0; }
uint64_t chat_native_finish(unsigned char *out, size_t cap) { (void)out; (void)cap; return 0; }
