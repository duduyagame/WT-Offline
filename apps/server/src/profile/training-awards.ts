/** Grant missed and new tutorial rewards from persisted completion, once per account. */
import type { BlkBlock } from '@wto/blk';
import type { TrainingAward } from '../game-data/training-awards.ts';
import { addGoldenEagles } from './profile-currency.ts';
import { hasCompletedMission } from './profile-mission-progress.ts';
import { addResource, ownsResource } from './profile-resources.ts';
import { addUnlock, earnedUnlocks } from './profile-unlocks.ts';

export function grantTrainingAwards(profile: BlkBlock, awards: readonly TrainingAward[]): void {
  const completed = awards.filter((award) => hasCompletedMission(profile, award.mission));
  if (completed.length === 0) return;
  const earned = earnedUnlocks(profile);
  const grantUnlock = (id: string): void => {
    if (earned.has(id)) return;
    addUnlock(profile, id);
    earned.add(id);
  };
  for (const { decal, firstCompletion } of completed) {
    if (decal) {
      grantUnlock(decal);
      if (!ownsResource(profile, decal)) addResource(profile, decal, { silverLions: 0, goldenEagles: 0 });
    }
    if (firstCompletion && !earned.has(firstCompletion.id) && !firstCompletion.blockedBy.some((id) => earned.has(id))) {
      addGoldenEagles(profile, firstCompletion.goldenEagles);
      grantUnlock(firstCompletion.id);
    }
  }
}
