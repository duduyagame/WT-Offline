/** The full names of missions listed under "training" in the client's mission catalogue. */
import type { GameFiles } from './game-files.ts';
import { blockAt, stringList } from './datasets/blk-fields.ts';

export function readTrainingMissionNames(gameFiles: GameFiles): ReadonlySet<string> {
  const list = gameFiles.pack('char.vromfs.bin').readBlk('config/mislist.blk');
  const chapters = blockAt(list, 'training')?.blocks ?? [];
  return new Set(chapters.flatMap((chapter) =>
    stringList(chapter, 'm').map((mission) => `${chapter.name}/${mission}`)));
}
