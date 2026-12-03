/*
 * Temporarily pause stock tank movement for a LocalMP bot receiving custom physics inputs.
 * Only the native side changes the MoveSystem flag, so it can give control back if the script
 * stops renewing it. All other mission actions still go through the original daScript binding.
 */
#include "hook_config.h"
#include "local_mp_internal.h"
#include "local_mp_offsets.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>

#define DRIVE_CONTROL_ACTION "wtoGroundAiDriveControl"

typedef void (__fastcall *MissionActionFn)(const char *name, const void *blk);
typedef uint8_t *(__fastcall *AsGroundModelFn)(uint8_t *unit);

typedef struct GroundAiDriveControl {
    uint8_t *unit;
    uint8_t *move_system;
    uint32_t eid;
    float remaining_seconds;
    int stalled_logged;
} GroundAiDriveControl;

static MissionActionFn orig_mission_action;
static AsGroundModelFn as_ground_model;

/* Player IDs are one byte in the engine. */
static GroundAiDriveControl controls[UINT8_MAX + 1];
static SRWLOCK control_lock = SRWLOCK_INIT;

static uint8_t *get_move_system(uint8_t *unit)
{
    uint8_t *ground_model = as_ground_model(unit);
    return ground_model ? *(uint8_t **)(ground_model + g_lmp.ground_ai_move_system) : NULL;
}

static uint8_t *get_bot_owner(uint8_t *unit, uint32_t eid)
{
    uint8_t *owner = *(uint8_t **)(unit + LMP_UNIT_OFF_MPLAYER);
    if (owner == NULL || local_mp_is_local_mplayer(owner) ||
        owner != local_mp_find_mplayer(-1, owner[LMP_MP_OFF_PID]) ||
        *(int64_t *)(owner + LMP_MP_OFF_USER_ID) >= -1 ||
        *(uint32_t *)(owner + LMP_MP_OFF_UNIT_EID) != eid)
        return NULL;
    return owner;
}

static void give_back_drive(GroundAiDriveControl *control, const char *reason)
{
    uint8_t *unit = (uint8_t *)g_lmp_get_unit_by_eid(control->eid);

    /* The old unit or its movement component may already have been destroyed. */
    if (unit == control->unit && get_move_system(unit) == control->move_system)
        control->move_system[g_lmp.ground_ai_move_inactive] = 0;
    log_line("local_mp: ground AI returned drive eid=%#lx (%s)", (unsigned long)control->eid, reason);
    memset(control, 0, sizeof(*control));
}

static void release_by_eid(uint32_t eid, const char *reason)
{
    size_t i;
    for (i = 0; i < sizeof(controls) / sizeof(controls[0]); i++) {
        if (controls[i].unit == NULL)
            continue;
        if (eid == 0 || controls[i].eid == eid)
            give_back_drive(&controls[i], reason);
    }
}

static void update_drive_control(uint32_t eid, uint32_t hold_ms)
{
    uint8_t *unit;
    uint8_t *move_system;
    uint8_t *owner;
    GroundAiDriveControl *control;
    uint8_t *inactive;

    if (hold_ms == 0) {
        release_by_eid(eid, eid == 0 ? "mission reset" : "script released");
        return;
    }
    if (eid == 0 || !local_mp_is_host())
        return;
    unit = (uint8_t *)g_lmp_get_unit_by_eid(eid);
    move_system = get_move_system(unit);
    owner = move_system ? get_bot_owner(unit, eid) : NULL;
    if (owner == NULL)
        return;
    control = &controls[owner[LMP_MP_OFF_PID]];
    if (control->unit != NULL &&
        (control->eid != eid || control->unit != unit || control->move_system != move_system))
        give_back_drive(control, "vehicle changed");

    inactive = move_system + g_lmp.ground_ai_move_inactive;
    if (control->unit == NULL) {
        if (*inactive)
            return; /* Leave mission-disabled vehicles under their existing owner. */
        control->unit = unit;
        control->move_system = move_system;
        control->eid = eid;
        *inactive = 1;
        log_line("local_mp: ground AI acquired drive eid=%#lx", (unsigned long)eid);
    }
    control->remaining_seconds = (float)hold_ms / 1000.0f;
    control->stalled_logged = 0;
}

static int read_uint(const void *blk, const char *key, uint32_t *out)
{
    const char *value = g_lmp_datablock_get_str(blk, key, "");
    char *end;
    unsigned long parsed;

    if (value == NULL || *value < '0' || *value > '9')
        return 0;
    errno = 0;
    parsed = strtoul(value, &end, 0);
    if (errno != 0 || *end != 0)
        return 0;
    *out = (uint32_t)parsed;
    return 1;
}

static void __fastcall hook_mission_action(const char *name, const void *blk)
{
    uint32_t eid, hold_ms;

    if (name == NULL || strcmp(name, DRIVE_CONTROL_ACTION) != 0) {
        orig_mission_action(name, blk);
        return;
    }
    if (blk == NULL || !read_uint(blk, "eid", &eid) || !read_uint(blk, "holdMs", &hold_ms))
        return;
    if (hold_ms > 0 && (eid == 0 || !local_mp_is_host()))
        return;
    AcquireSRWLockExclusive(&control_lock);
    update_drive_control(eid, hold_ms);
    ReleaseSRWLockExclusive(&control_lock);
}

void local_mp_ground_ai_update(float dt)
{
    size_t i;
    int hosting;

    if (orig_mission_action == NULL)
        return;
    hosting = local_mp_is_host();
    AcquireSRWLockExclusive(&control_lock);
    for (i = 0; i < sizeof(controls) / sizeof(controls[0]); i++) {
        GroundAiDriveControl *control = &controls[i];
        uint8_t *unit, *owner;
        if (control->unit == NULL)
            continue;
        if (!hosting) {
            give_back_drive(control, "session ended");
            continue;
        }
        unit = (uint8_t *)g_lmp_get_unit_by_eid(control->eid);
        owner = unit == control->unit ? get_bot_owner(unit, control->eid) : NULL;
        if (owner == NULL || owner[LMP_MP_OFF_PID] != i || get_move_system(unit) != control->move_system) {
            give_back_drive(control, "vehicle changed");
            continue;
        }
        if (dt > 0.0f)
            control->remaining_seconds -= dt;
        if (control->remaining_seconds <= 0.0f) {
            if (config_ground_ai_return_to_stock()) {
                give_back_drive(control, "script stopped renewing control");
            } else if (!control->stalled_logged) {
                control->stalled_logged = 1;
                log_line("local_mp: ground AI control stalled eid=%#lx (auto-return disabled; stock movement kept paused)",
                    (unsigned long)control->eid);
            }
        }
    }
    ReleaseSRWLockExclusive(&control_lock);
}

int install_local_mp_ground_ai_hooks(void)
{
    LocalMpHookSpec hooks[] = {
        { "das_call_mission_action", g_lmp.ground_ai_mission_action, (void *)&hook_mission_action, (void **)&orig_mission_action },
    };

    as_ground_model = (AsGroundModelFn)g_lmp.ground_ai_as_ground_model;
    return local_mp_queue_hooks("local_mp_ground_ai", hooks, sizeof(hooks) / sizeof(hooks[0]));
}
