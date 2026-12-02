/** First-completion unlocks and decals shown by the stock training UI. */
import { findParam, type BlkBlock } from '@wto/blk';
import { blockAt, boolField, stringField, stringList } from './datasets/blk-fields.ts';
import type { GameFiles } from './game-files.ts';

export interface TrainingAward {
  readonly mission: string;
  readonly decal?: string;
  readonly firstCompletion?: { readonly id: string; readonly goldenEagles: number; readonly blockedBy: readonly string[] };
}

export function readTrainingAwards(gameFiles: GameFiles, trainingMissions: ReadonlySet<string>): TrainingAward[] {
  const pack = gameFiles.pack('char.vromfs.bin');
  const training = blockAt(pack.readBlk('config/pve_awards.blk'), 'training');
  const awards = new Map<string, BlkBlock>(training?.blocks.map((entry) => [entry.name, entry]));
  const unlocks = new Map<string, BlkBlock>();
  for (const entry of pack.readBlk('config/unlocks.blk').blocks) {
    const id = stringField(entry, 'id');
    if (id) unlocks.set(id, entry);
  }
  const result: TrainingAward[] = [];
  for (const fullName of trainingMissions) {
    const mission = fullName.slice(fullName.indexOf('/') + 1);
    const award = awards.get(mission);
    if (!award) continue;
    const decalId = stringField(award, 'decal');
    const decal = decalId && stringField(unlocks.get(decalId), 'type') === 'decal' ? decalId : undefined;
    const firstCompletion = firstCompletionAward(award, mission, unlocks);
    if (decal || firstCompletion) result.push({
      mission: fullName, ...(decal ? { decal } : {}), ...(firstCompletion ? { firstCompletion } : {}),
    });
  }
  return result;
}

function firstCompletionAward(award: BlkBlock, mission: string, unlocks: ReadonlyMap<string, BlkBlock>): TrainingAward['firstCompletion'] {
  const id = stringField(award, 'oneTimeAwardUnlock');
  if (!id) return undefined;
  const unlock = unlocks.get(id);
  if (stringField(unlock, 'type') !== 'award') return undefined;
  const amount = unlock && findParam(unlock, 'amount_gold')?.value;
  const mode = blockAt(unlock, 'mode');
  // The documented reward in 2.61.0.58 is a shared first-basic-training unlock.
  if (amount?.type !== 'int' || amount.value <= 0 ||
      stringField(mode, 'type') !== 'char_mission_list' || !stringList(mode, 'name').includes(mission)) return undefined;

  const blockedBy = mode?.blocks.flatMap((condition) =>
    condition.name === 'condition' && stringField(condition, 'type') === 'char_unlocked' && boolField(condition, 'positive') === false
      ? stringList(condition, 'unlock') : []) ?? [];
  const hideIfEarned = stringField(award, 'hideOneTimeAwardIfUnlockIsOpen');
  if (hideIfEarned) blockedBy.push(hideIfEarned);
  return { id, goldenEagles: amount.value, blockedBy };
}
