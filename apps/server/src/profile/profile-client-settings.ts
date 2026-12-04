/**
 * Client-writable profile preferences persisted via `cln_update`
 * (aces.exe 2.61.0.37 `ClientEconomicState::saveOnline` -> `EconomicState::serialize` 0x917870,
 * mode 0x80 `CHARSRV_GET_FROM_CLIENT`):
 * - hangar toggles `autoRefillWeapons:b`, `autoRepairAircrafts:b`, `autoBuyModifications:b` (0x918ef0);
 * - privacy / save metadata `onlineSaveVersion:i`, `allowToBeAddedToContacts:b`, `allowToBeAddedToLB:b` (0x9179d4..0x917a4c);
 * - `classinessMarkPriorities:i64` (0x92b2cb);
 * - sub-block `mapPreferences` (0x927530 -> 0x9483d0).
 * - per-vehicle `hangar/<vehicle>/lastSkin:t` (2.61.0.58 customization save).
 *
 * Empty shell blocks that `saveOnline` (mode 0x20) also emits (`entitlementsInfo{}`,
 * `pveProgress{}`, `weaponPresets{}` — custom weapon presets use `cln_save_weapon_presets`, and
 * mode 0x80 skips `weaponPresets` at 0x9677d8) are intentionally ignored so server-authoritative
 * state is preserved.
 */
import { ensureBlock, findBlock, findParam, setParam, type BlkBlock } from '@wto/blk';
import { setVehicleLastSkin } from './profile-hangar.ts';
import { disableUserLogs } from './profile-trophies-log.ts';

const BOOL_SETTINGS = [
  'autoRefillWeapons',
  'autoRepairAircrafts',
  'autoBuyModifications',
  'allowToBeAddedToContacts',
  'allowToBeAddedToLB',
] as const;

/**
 * Whether hangar ammunition/expendable auto-refill is enabled (`EconomicState` +0xe979).
 * Defaults to `true` when absent from `profile.blk`, matching `aces.exe` 0x90b6a0 and 0x918ef0.
 */
export function isAutoRefillWeaponsEnabled(profile: BlkBlock): boolean {
  const param = findParam(profile, 'autoRefillWeapons')?.value;
  return param?.type === 'bool' ? param.value : true;
}

/** Whether vehicles are repaired automatically after a battle (`EconomicState` +0xe978); `true` when absent (0x90b6a0). */
export function isAutoRepairEnabled(profile: BlkBlock): boolean {
  const param = findParam(profile, 'autoRepairAircrafts')?.value;
  return param?.type === 'bool' ? param.value : true;
}

export function applyClientProfileUpdate(profile: BlkBlock, request: BlkBlock): void {
  for (const name of BOOL_SETTINGS) {
    const param = findParam(request, name)?.value;
    if (param?.type === 'bool') setParam(profile, name, param);
  }
  const onlineSaveVer = findParam(request, 'onlineSaveVersion')?.value;
  if (onlineSaveVer?.type === 'int') setParam(profile, 'onlineSaveVersion', onlineSaveVer);

  const markPriorities = findParam(request, 'classinessMarkPriorities')?.value;
  if (markPriorities?.type === 'int64') setParam(profile, 'classinessMarkPriorities', markPriorities);

  const mapPreferences = findBlock(request, 'mapPreferences');
  if (mapPreferences) {
    const target = ensureBlock(profile, 'mapPreferences');
    const cloned = structuredClone(mapPreferences);
    target.params = cloned.params;
    target.blocks = cloned.blocks;
  }

  for (const vehicle of findBlock(request, 'hangar')?.blocks ?? []) {
    const skin = findParam(vehicle, 'lastSkin')?.value;
    if (skin?.type === 'string') setVehicleLastSkin(profile, vehicle.name, skin.value);
  }

  const userlogs = findBlock(request, 'userlogs');
  if (userlogs) {
    const idsToDisable = userlogs.blocks
      .filter((entry) => {
        const flag = findParam(entry, 'haveToDisable')?.value;
        return flag?.type === 'bool' && flag.value;
      })
      .map((entry) => entry.name);
    if (idsToDisable.length > 0) disableUserLogs(profile, idsToDisable);
  }
}
