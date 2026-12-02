/** Maps each supported char action to its protocol handler. */
import type { AccountStore } from '../../accounts/account-store.ts';
import type { ClanStore } from '../../clans/clan-store.ts';
import type { CloudSettingsStore } from '../../cloud-settings/cloud-settings-store.ts';
import type { CrewSkillCatalogue } from '../../crew/crew-skill-rules.ts';
import type { DecorShop } from '../../decor/decor-purchase.ts';
import type { ClanEconomy } from '../../game-data/datasets/clan-economy.ts';
import type { InventoryCatalogue } from '../../inventory/itemdef-catalogue.ts';
import type { TrophyCatalogue } from '../../inventory/trophy-catalogue.ts';
import type { ItemCatalogue } from '../../items/item-catalogue.ts';
import type { EquipmentCatalogue } from '../../modifications/equipment-catalogue.ts';
import type { PlayerProfiles } from '../../profile/player-profiles.ts';
import type { ResearchRules } from '../../research/research-rules.ts';
import type { StoreCatalogue } from '../../store/store-catalogue.ts';
import type { UnlockShop } from '../../unlocks/unlock-purchase.ts';
import type { CharActionHandler } from '../char-action.ts';
import { acceptEula } from './agreement-actions.ts';
import {
  clanChangeInfoAction,
  clanCreateAction,
  clanDisbandAction,
  clanFindByPrefixAction,
  clanGetAction,
  clanGetLeaderboardAction,
  clanGetLogAction,
  clanLeaveAction,
  clanMembershipRequestAction,
  clanMembersUpgradeAction,
  clansListShortInfoAction,
  clanSetMembershipReqAction,
  clanSyncProfileAction,
  clanUpgradeAction,
} from './clan-actions.ts';
import {
  clanAcceptCandidateAction,
  clanChangeMemberRoleAction,
  clanDismissMemberAction,
  clanEditBlacklistAction,
  clanRejectCandidateAction,
  setClanBestRewardsAction,
} from './clan-moderation-actions.ts';
import { clientUpdateAction } from './client-update-actions.ts';
import { bulkSetGblkAction, getGeneralBlkAction, getMetaBlkAction, setGeneralBlkAction } from './cloud-settings-actions.ts';
import { bulkTrainCrews, trainCrew } from './crew-actions.ts';
import { purchaseSkillPointsAction, specializeCrewAction, upgradeCrewAction } from './crew-skill-actions.ts';
import { buyResourceAction } from './decor-actions.ts';
import { saveDecorLayoutsAction } from './decor-layout-actions.ts';
import {
  buyTrophyAction,
  consumeInventoryItemAction,
  inventoryExchangeAction,
  multiConsumeInventoryItemsAction,
  purchaseInventoryItemAction,
  recycleItemsAction,
} from './inventory-actions.ts';
import { activateBoosterAction, activateDiscountAction, applySpareItemAction, buyItemAction, startWagerAction } from './item-actions.ts';
import {
  buyAllModificationsAction,
  buyModificationAction,
  buySparesAction,
  buyWeaponsAction,
  enableModificationsAction,
  saveWeaponPresetsAction,
  setUnitSelectedMrankAction,
} from './modification-actions.ts';
import { entitlementsFull, initialMeta, legacyUserData } from './online-init-actions.ts';
import { savePilotAppearanceAction, saveShowcaseAction, selectTitleAction, showcasesAction, usersTerseInfoAction } from './player-card-actions.ts';
import { priceEx } from './price-actions.ts';
import { buyAircraft, buySlot } from './purchase-actions.ts';
import { convertExp, moveExpToModuleAction, moveExpToUnitAction, resetResearchable, setResearchable } from './research-actions.ts';
import { buyNotResearchedClanUnitAction, flushClanExpToUnitAction, setResearchClanUnitAction } from './squadron-research-actions.ts';
import { setStartingInfo } from './starting-info-actions.ts';
import { buyEntitlementAction, entitlementsPriceEx } from './store-actions.ts';
import { buyUnlockAction } from './unlock-actions.ts';
import type { RepairRules } from '../../repair/repair-rules.ts';
import { finishBattleAction, type BattleActionDependencies } from './battle-actions.ts';
import { hangarMiscActionEntries } from './hangar-misc-actions.ts';

export interface ClanActionDependencies {
  readonly store: ClanStore;
  readonly economy: ClanEconomy;
}

export interface ActionDependencies {
  readonly profiles: PlayerProfiles;
  readonly accounts: AccountStore;
  readonly trainingMissions: ReadonlySet<string>;
  readonly research: ResearchRules;
  readonly equipment: EquipmentCatalogue;
  readonly crew: CrewSkillCatalogue;
  readonly decor: DecorShop;
  readonly unlocks: UnlockShop;
  readonly items: ItemCatalogue;
  readonly repair: RepairRules;
  readonly store: StoreCatalogue;
  readonly inventory: InventoryCatalogue;
  readonly trophies: TrophyCatalogue;
  readonly clans?: ClanActionDependencies;
  readonly cloudSettings?: CloudSettingsStore;
  readonly battle?: BattleActionDependencies;
  readonly notifyInventoryChanged?: () => void;
}

export function actionTable(deps: ActionDependencies): ReadonlyMap<string, CharActionHandler> {
  const entries: Array<[string, CharActionHandler]> = [
    ...coreActionEntries(deps),
    ...hangarMiscActionEntries(deps),
    ...(deps.clans ? clanActionEntries(deps, deps.clans) : []),
    ...(deps.cloudSettings ? cloudActionEntries(deps.accounts, deps.cloudSettings) : []),
    ...(deps.battle ? [['cln_wto_finish_battle', finishBattleAction(deps, deps.battle)] as [string, CharActionHandler]] : []),
  ];
  return new Map<string, CharActionHandler>(entries);
}

function coreActionEntries(deps: ActionDependencies): Array<[string, CharActionHandler]> {
  const notifyInventory = deps.notifyInventoryChanged ?? (() => {});
  const { techTree } = deps.research;
  return [
    ['cln_get_initial_meta', initialMeta(deps.accounts, deps.cloudSettings)],
    ['cln_upd_entitlements_full', entitlementsFull(deps.profiles, deps.accounts)],
    ['cln_legacy_get_userdata', legacyUserData(deps.profiles, deps.accounts)],
    ['cln_update', clientUpdateAction(deps.profiles, deps.accounts, deps.trainingMissions)],
    ['cln_accept_eula', acceptEula(deps.profiles, deps.accounts)],
    ['cln_set_starting_info', setStartingInfo(deps.profiles, deps.accounts)],
    ['cln_bulk_train_aircraft', bulkTrainCrews(deps.profiles, deps.accounts, deps.crew)],
    ['cln_train_aircraft', trainCrew(deps.profiles, deps.accounts, deps.crew)],
    ['cln_set_researchable', setResearchable(deps.profiles, deps.accounts, deps.research, deps.equipment)],
    ['cln_reset_researchable', resetResearchable(deps.profiles, deps.accounts, deps.research)],
    ['cln_convert_exp', convertExp(deps.profiles, deps.accounts, deps.research)],
    ['cln_move_exp_to_unit', moveExpToUnitAction(deps.profiles, deps.accounts, deps.research)],
    ['cln_move_exp_to_module', moveExpToModuleAction(deps.profiles, deps.accounts, deps.equipment)],
    ['cln_buy_aircraft', buyAircraft(deps.profiles, deps.accounts, deps.research)],
    ['cln_buy_slot', buySlot(deps.profiles, deps.accounts, deps.research)],
    ['cln_get_price_ex', priceEx({ techTree, equipment: deps.equipment, decor: deps.decor, crew: deps.crew, unlocks: deps.unlocks, items: deps.items, trophies: deps.trophies, repair: deps.repair })],
    ['cln_buy_modification', buyModificationAction(deps.profiles, deps.accounts, deps.equipment)],
    ['cln_buy_all_modification', buyAllModificationsAction(deps.profiles, deps.accounts, deps.equipment)],
    ['cln_buy_spare_aircrafts', buySparesAction(deps.profiles, deps.accounts, deps.equipment)],
    ['cln_buy_unlock', buyUnlockAction(deps.profiles, deps.accounts, deps.unlocks)],
    ['cln_buy_weapon', buyWeaponsAction(deps.profiles, deps.accounts, deps.equipment)],
    ['cln_save_weapon_presets', saveWeaponPresetsAction(deps.profiles, deps.accounts, deps.equipment)],
    ['cln_enable_modifications', enableModificationsAction(deps.profiles, deps.accounts, deps.equipment)],
    ['cln_set_unit_selected_mrank', setUnitSelectedMrankAction(deps.profiles, deps.accounts, deps.equipment)],
    ['cln_upgrade_crew', upgradeCrewAction(deps.profiles, deps.accounts, deps.crew)],
    ['cln_purchase_skill_points', purchaseSkillPointsAction(deps.profiles, deps.accounts, deps.crew)],
    ['cln_specialize_crew', specializeCrewAction(deps.profiles, deps.accounts, deps.crew)],
    ['cln_select_title', selectTitleAction(deps.profiles, deps.accounts)],
    ['cln_save_pilot_appearance', savePilotAppearanceAction(deps.profiles, deps.accounts)],
    ['cln_get_users_terse_info', usersTerseInfoAction(deps.profiles, deps.accounts, techTree, deps.clans?.store)],
    ['cln_save_profile_showcase', saveShowcaseAction(deps.profiles, deps.accounts)],
    ['cln_get_showcases', showcasesAction(deps.profiles, deps.accounts, techTree)],
    ['cln_buy_resource', buyResourceAction(deps.profiles, deps.accounts, deps.decor)],
    ['cln_save_decals', saveDecorLayoutsAction(deps.profiles, deps.accounts, 'decals')],
    ['cln_save_attachables', saveDecorLayoutsAction(deps.profiles, deps.accounts, 'attachables')],
    ['cln_buy_item', buyItemAction(deps.profiles, deps.accounts, deps.items)],
    ['cln_set_current_booster', activateBoosterAction(deps.profiles, deps.accounts)],
    ['cln_set_current_personal_discount', activateDiscountAction(deps.profiles, deps.accounts, deps.items)],
    ['cln_set_current_wager', startWagerAction(deps.profiles, deps.accounts, deps.items)],
    ['cln_apply_spare_item', applySpareItemAction(deps.profiles, deps.accounts, deps.items, techTree)],
    ['cln_get_entitlements_price_ex', entitlementsPriceEx(deps.store)],
    ['cln_buy_entitlement', buyEntitlementAction(deps.profiles, deps.accounts, deps.store)],
    ['cln_consume_inventory_item', consumeInventoryItemAction(deps.profiles, deps.accounts, deps.inventory, deps.items, notifyInventory)],
    ['cln_multi_consume_inventory_item_json', multiConsumeInventoryItemsAction(deps.profiles, deps.accounts, deps.inventory, deps.items, notifyInventory)],
    ['cln_inventory_purchase_item', purchaseInventoryItemAction(deps.profiles, deps.accounts, deps.inventory, notifyInventory)],
    ['cln_recycle_items', recycleItemsAction(deps.profiles, deps.accounts, deps.items, notifyInventory)],
    ['cln_inventory_exchange_items', inventoryExchangeAction(deps.profiles, deps.accounts, deps.inventory)],
    ['cln_buy_trophy', buyTrophyAction(deps.profiles, deps.accounts, deps.trophies, deps.items)],
  ];
}

function clanActionEntries(deps: ActionDependencies, clans: ClanActionDependencies): Array<[string, CharActionHandler]> {
  return [
    ['cln_clan_get', clanGetAction(deps.accounts, clans.store)],
    ['cln_clan_get_leaderboard', clanGetLeaderboardAction(clans.store)],
    ['cln_clan_find_by_prefix', clanFindByPrefixAction(clans.store)],
    ['cln_clans_list_get_short_info', clansListShortInfoAction(clans.store)],
    ['cln_clan_get_log', clanGetLogAction(deps.accounts, clans.store)],
    ['cln_clan_create', clanCreateAction(deps.profiles, deps.accounts, clans.store, clans.economy)],
    ['cln_clan_change_info', clanChangeInfoAction(deps.profiles, deps.accounts, clans.store, clans.economy)],
    ['cln_clan_upgrade', clanUpgradeAction(deps.profiles, deps.accounts, clans.store, clans.economy)],
    ['cln_clan_members_upgrade', clanMembersUpgradeAction(deps.profiles, deps.accounts, clans.store, clans.economy)],
    ['cln_clan_set_membership_requirements', clanSetMembershipReqAction(deps.accounts, clans.store)],
    ['cln_clan_membership_request', clanMembershipRequestAction(deps.profiles, deps.accounts, clans.store)],
    ['cln_clan_leave', clanLeaveAction(deps.profiles, deps.accounts, clans.store)],
    ['cln_clan_disband', clanDisbandAction(deps.profiles, deps.accounts, clans.store)],
    ['cln_clan_sync_profile_and_clan', clanSyncProfileAction(deps.profiles, deps.accounts, clans.store)],
    ['ano_clan_accept_membership_request', clanAcceptCandidateAction(deps.profiles, deps.accounts, clans.store)],
    ['ano_clan_reject_membership_request', clanRejectCandidateAction(deps.profiles, deps.accounts, clans.store)],
    ['ano_clan_dismiss_member', clanDismissMemberAction(deps.profiles, deps.accounts, clans.store)],
    ['ano_clan_change_member_role', clanChangeMemberRoleAction(deps.profiles, deps.accounts, clans.store)],
    ['ano_clan_edit_blacklist', clanEditBlacklistAction(deps.accounts, clans.store)],
    ['cln_set_clan_best_rewards', setClanBestRewardsAction(deps.accounts, clans.store)],
    ['cln_set_research_clan_unit', setResearchClanUnitAction(deps.profiles, deps.accounts, clans.store, deps.research)],
    ['cln_flush_clan_exp_to_unit', flushClanExpToUnitAction(deps.profiles, deps.accounts, clans.store, deps.research)],
    ['cln_buy_not_researched_clans_unit', buyNotResearchedClanUnitAction(deps.profiles, deps.accounts, clans.store, deps.research)],
  ];
}

function cloudActionEntries(accounts: AccountStore, cloudSettings: CloudSettingsStore): Array<[string, CharActionHandler]> {
  return [
    ['cln_get_meta_blk', getMetaBlkAction(accounts, cloudSettings)],
    ['cln_get_general_blk', getGeneralBlkAction(accounts, cloudSettings)],
    ['cln_set_general_blk', setGeneralBlkAction(accounts, cloudSettings)],
    ['cln_bulk_set_gblk', bulkSetGblkAction(accounts, cloudSettings)],
  ];
}
