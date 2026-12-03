import { useTranslation } from 'react-i18next';
import type { InstallRecord } from '@shared/schemas/install.ts';
import type { MaintenanceInfo, MaintenanceRequest } from '@shared/schemas/maintenance.ts';
import { Notice } from '../../components/Notice.tsx';
import { Row } from '../../components/Row.tsx';

interface CopyMaintenanceControlsProps {
  readonly record: InstallRecord;
  readonly info: MaintenanceInfo | null;
  readonly busy: boolean;
}

interface CopyMaintenanceActionsProps extends CopyMaintenanceControlsProps {
  readonly onRun: (operation: 'update' | 'compact' | 'check' | 'repair') => void;
  readonly onChooseSource: () => void;
  readonly onConfirmSteam: (locations: NonNullable<MaintenanceRequest['steamLocations']>) => void;
}

export function CopyMaintenanceActions({ record, info, busy, onRun, onChooseSource, onConfirmSteam }: CopyMaintenanceActionsProps) {
  const { t, i18n } = useTranslation();
  const steam = info?.steamLocations;
  const updateHint = info?.sourceVersion
    ? t(info.updateAvailable
      ? (record.hardlinkedFiles?.length
        ? (info.updatePreservesSpaceSaving ? 'copies.maintenance.updateKeepsSpaceSaving' : 'copies.maintenance.updateDetaches')
        : 'copies.maintenance.newVersion')
      : 'copies.maintenance.currentVersion', { version: info.sourceVersion })
    : t(record.sourcePath ? (info ? 'copies.maintenance.noSource' : 'copies.maintenance.phase.checking') : 'copies.maintenance.sourceNotSet');
  return (
    <>
      {info?.steamConfirmationRequired && steam && (
        <Notice tone="warning">
          <p>{t('steam.maintenanceWarning')}</p>
          <p className="small">{steam.copyPath}<br />{steam.dataPath}</p>
          <button type="button" className="button" disabled={busy}
            onClick={() => onConfirmSteam({ copyPath: steam.copyPath, dataPath: steam.dataPath })}>
            {t('steam.confirmLocations')}
          </button>
        </Notice>
      )}
      <Row label={t('copies.maintenance.update')} hint={record.sourcePath ? <>{record.sourcePath}<br />{updateHint}</> : updateHint}>
        <button type="button" className="button" disabled={busy} onClick={onChooseSource}>
          {t(record.sourcePath ? 'copies.maintenance.changeSource' : 'copies.maintenance.setSource')}
        </button>
        <button type="button" className={info?.updateAvailable ? 'button button-primary' : 'button'}
          disabled={busy || !info?.updateAvailable} onClick={() => onRun('update')}>
          {t('copies.maintenance.updateAction')}
        </button>
      </Row>
      <Row label={t('copies.maintenance.spaceSaving')} hint={info?.spaceSavingAvailable
        ? t('copies.maintenance.spaceSavingHint') : t('copies.maintenance.spaceSavingUnavailable')}>
        <button type="button" className="button" disabled={busy || !info?.spaceSavingAvailable}
          onClick={() => onRun('compact')}>{t('copies.maintenance.compactAction')}</button>
      </Row>
      <Row label={t('copies.maintenance.check')} hint={record.lastCheckedAt
        ? t('copies.maintenance.lastCheck', { date: new Date(record.lastCheckedAt).toLocaleString(i18n.language) })
        : t('copies.maintenance.checkHint')}>
        <button type="button" className="button" disabled={busy} onClick={() => onRun('check')}>
          {t('copies.maintenance.check')}
        </button>
      </Row>
      <Row label={t('copies.maintenance.repair')} hint={t('copies.maintenance.repairHint')}>
        <button type="button" className="button" disabled={busy} onClick={() => onRun('repair')}>
          {t('copies.maintenance.repairAction')}
        </button>
      </Row>
    </>
  );
}

export interface CopyRemovalOptions {
  readonly deleteData: boolean;
}

interface CopyRemovalProps extends CopyMaintenanceControlsProps {
  readonly options: CopyRemovalOptions | null;
  readonly onOptionsChange: (options: CopyRemovalOptions | null) => void;
  readonly onRemove: (deleteData: boolean) => void;
}

export function CopyRemoval({ record, info, busy, options, onOptionsChange, onRemove }: CopyRemovalProps) {
  const { t } = useTranslation();
  const steam = info?.steamLocations;
  const unlinkOnly = steam?.copyInSteam === true;
  const canDeleteData = !unlinkOnly && !steam?.dataInSteam;
  const action = t(unlinkOnly ? 'copies.maintenance.unlink' : 'copies.maintenance.confirm');

  return (
    <>
      <Row label={t(unlinkOnly ? 'copies.maintenance.unlink' : 'copies.maintenance.delete')}
        hint={t(unlinkOnly ? 'copies.maintenance.unlinkHint' : 'copies.maintenance.deleteHint')}>
        <button type="button" className="button" disabled={busy || !info}
          onClick={() => onOptionsChange({ deleteData: false })}>
          {t(unlinkOnly ? 'copies.maintenance.unlinkAction' : 'copies.maintenance.deleteAction')}
        </button>
      </Row>
      {options && (
        <section className="maintenance-confirm" role="group" aria-label={action}>
          <p>{t(unlinkOnly ? 'copies.maintenance.unlinkLocation' : 'copies.maintenance.deleteLocation', { path: steam?.copyPath ?? record.copyPath })}</p>
          {canDeleteData && (
            <label className="check">
              <input type="checkbox" checked={options.deleteData} disabled={busy}
                onChange={(event) => onOptionsChange({ deleteData: event.target.checked })} />
              {t('copies.maintenance.deleteData', { path: record.dataPath })}
            </label>
          )}
          <div className="copy-list-actions">
            <button type="button" className="button" disabled={busy} onClick={() => onOptionsChange(null)}>{t('wizard.cancel')}</button>
            <button type="button" className="button button-primary" disabled={busy} onClick={() => onRemove(canDeleteData && options.deleteData)}>
              {action}
            </button>
          </div>
        </section>
      )}
    </>
  );
}
