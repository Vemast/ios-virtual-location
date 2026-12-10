#ifndef PINLOCK_CORE_H
#define PINLOCK_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

int32_t pinlock_init(const char *data_dir);
int32_t pinlock_has_pairing_file(void);
int32_t pinlock_save_pairing_file(const uint8_t *bytes, size_t len);
char *pinlock_get_wg_config(void);
int32_t pinlock_set_config(const char *device_ip, int32_t use_internal_wg);
int32_t pinlock_set_rp_port(uint16_t port);
int32_t pinlock_pair_on_device(void);
int32_t pinlock_start_wg(void);
int32_t pinlock_stop_wg(void);
int32_t pinlock_lock_location(double lat, double lng);
int32_t pinlock_reset_location(void);
int32_t pinlock_reset_location_with_anchor(double lat, double lng, int32_t has_anchor);
int32_t pinlock_nudge_reconnect(void);
int32_t pinlock_download_ddi(void);
int32_t pinlock_has_cached_ddi(void);
char *pinlock_get_status_json(void);
char *pinlock_get_logs_json(void);
void pinlock_free_string(char *ptr);

#ifdef __cplusplus
}
#endif

#endif /* PINLOCK_CORE_H */
