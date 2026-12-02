/**
 * `cln_update` (aces.exe 2.61.0.37 0x29f3ee, job type 3 -> `onUpdateProfile`):
 * triggered by `save_online_single_job` when the client marks seen user logs as disabled
 * (`scripts/userLog/userlogUtils.nut` `disableSeenUserlogs`, tag 223) or updates hangar
 * auto-repair / auto-refill / auto-buy-modifications and map preferences. On returning from
 * training, 2.61.0.58 sends the result as `missionAwards` while `pveProgress` is empty.
 * Answers the whole updated profile.
 */
import { findBlock, findParam, type BlkBlock } from '@wto/blk';
import type { AccountStore } from '../../accounts/account-store.ts';
import { boolField, stringField } from '../../game-data/datasets/blk-fields.ts';
import { applyClientProfileUpdate } from '../../profile/profile-client-settings.ts';
import { recordMissionCompleted } from '../../profile/profile-mission-progress.ts';
import type { PlayerProfiles } from '../../profile/player-profiles.ts';
import { ACCEPTED } from '../../research/rule-outcome.ts';
import type { CharActionHandler } from '../char-action.ts';
import { ruleAction } from './rule-answer.ts';

export function clientUpdateAction(profiles: PlayerProfiles, accounts: AccountStore,
                                   trainingMissions: ReadonlySet<string>): CharActionHandler {
  return ruleAction(profiles, accounts, (payload) => (profile) => {
    applyClientProfileUpdate(profile, payload);
    applyTrainingResult(profile, payload, trainingMissions);
    return ACCEPTED;
  });
}

/** Repeated results only set completion flags; they neither clear progress nor grant rewards. */
function applyTrainingResult(profile: BlkBlock, request: BlkBlock, trainingMissions: ReadonlySet<string>): void {
  const result = findBlock(request, 'missionAwards');
  if (!result || stringField(result, 'gameModeName') !== 'training' ||
      boolField(result, 'success') !== true || boolField(result, 'early') !== false ||
      boolField(result, 'onlineGame') !== false) return;

  const chapter = stringField(result, 'chapterName');
  const mission = stringField(result, 'missionName');
  const difficulty = findParam(result, 'difficulty')?.value;
  if (!chapter || !mission || difficulty?.type !== 'int' ||
      (difficulty.value !== 0 && difficulty.value !== 1 && difficulty.value !== 2)) return;

  const fullName = `${chapter}/${mission}`;
  if (trainingMissions.has(fullName)) recordMissionCompleted(profile, fullName, difficulty.value);
}
