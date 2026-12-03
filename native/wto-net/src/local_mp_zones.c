/* Air Arcade mini-base awards. Observe actual enemy zone health lost in the stock applying
 * function, not the requested blast damage or the HUD notification (which lacks the actor).
 * This leaves ticket changes, airfields and the original damage routine untouched.
 */
#include "local_mp_internal.h"
#include "local_mp_offsets.h"

#include <math.h>

/* expEventConsts.nut, in the 2.61.0.58 client. */
#define EXP_DESTROY_ZONE_CODE 3u
#define EXP_DAMAGE_ZONE_CODE 17u
#define ZONE_HEALTH_SCALE 10000

typedef void (__fastcall *ApplyZoneDamageFn)(uint8_t *zone, const uint8_t *offender, float damage, float contribution);
static ApplyZoneDamageFn orig_apply_zone_damage;

static int32_t remaining_health(float health, float max_health)
{
    return (int32_t)(health / max_health * ZONE_HEALTH_SCALE + 0.5f);
}

static void award_zone_event(uint8_t *mp, uint32_t code, float score, int32_t damage)
{
    LocalMpAwardEvent award = { code, NULL, 0, 0, NULL, damage };
    if (score <= 0.0f)
        return;
    local_mp_add_mplayer_score(mp, score, code);
    local_mp_mark_mplayer_dirty(mp);
    local_mp_report_award_event(&award);
}

static uint8_t *zone_attacker(const uint8_t *zone, const uint8_t *offender)
{
    int32_t zone_team;
    int32_t attacker_team;
    uint8_t *mp;
    if (zone == NULL || offender == NULL || *(const uint16_t *)offender == 0xffffu ||
        (*(const uint16_t *)(zone + g_lmp.zone_flags) & g_lmp.zone_airfield_flag) != 0)
        return NULL;
    zone_team = zone[g_lmp.zone_team];
    attacker_team = *(const int32_t *)(offender + LMP_OFFENDER_OFF_ARMY);
    if ((zone_team != 1 && zone_team != 2) || attacker_team != 3 - zone_team)
        return NULL;
    mp = local_mp_find_mplayer(*(const int64_t *)(offender + LMP_OFFENDER_OFF_UID), offender[LMP_OFFENDER_OFF_PID]);
    return local_mp_is_local_mplayer(mp) ? mp : NULL;
}

static void __fastcall hook_apply_zone_damage(uint8_t *zone, const uint8_t *offender, float damage, float contribution)
{
    uint8_t *mp = NULL;
    float before = 0.0f, max_health = 0.0f, damage_score = 0.0f, destroy_score = 0.0f;
    if (local_mp_is_host() && isfinite(damage) && damage > 0.0f) {
        /* Missing mission settings mean another mode; do not score or report there. */
        damage_score = local_mp_score_param("wtoScore_zoneDamagePerBase");
        destroy_score = local_mp_score_param("wtoScore_zoneDestroy");
        if (damage_score > 0.0f || destroy_score > 0.0f)
            mp = zone_attacker(zone, offender);
        if (mp != NULL) {
            before = *(const float *)(zone + g_lmp.zone_health);
            max_health = *(const float *)(zone + g_lmp.zone_max_health);
        }
    }

    orig_apply_zone_damage(zone, offender, damage, contribution);

    if (mp != NULL && isfinite(max_health) && before > 0.0f && before <= max_health &&
        *(const float *)(zone + g_lmp.zone_max_health) == max_health) {
        float after = *(const float *)(zone + g_lmp.zone_health);
        if (after >= 0.0f && after < before) {
            /* Quantize both endpoints rather than each hit: split/overkill hits never overcredit. */
            int32_t lost = remaining_health(before, max_health) - remaining_health(after, max_health);
            if (lost > 0)
                award_zone_event(mp, EXP_DAMAGE_ZONE_CODE, damage_score * lost / ZONE_HEALTH_SCALE, lost);
            if (after == 0.0f)
                award_zone_event(mp, EXP_DESTROY_ZONE_CODE, destroy_score, 0);
        }
    }
}

int install_local_mp_zone_hooks(void)
{
    const LocalMpHookSpec hooks[] = {
        { "apply_zone_damage", g_lmp.apply_zone_damage, (void *)&hook_apply_zone_damage, (void **)&orig_apply_zone_damage },
    };
    return local_mp_queue_hooks("local_mp_zones", hooks, sizeof(hooks) / sizeof(hooks[0]));
}
