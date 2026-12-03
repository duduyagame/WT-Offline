// Tactical posture arbitrator: arbitrates survival retreat, SPAA priority, high-ground cliff
// ridge dwell/reverse discipline, anti-clustering dispersion, and stabilizer-aware combat halts.
options indenting = 2
options no_global_heap = true
module wto_ai_tactics_common shared

require ecs
require math
require %appGame.wtoai.wto_ai_config_common
require %appGame.wtoai.wto_ai_math_common
require %appGame.wtoai.wto_ai_types_common
require %appGame.wtoai.wto_ai_terrain_common
require %appGame.wtoai.wto_ai_world_common
require %appGame.wtoai.wto_ai_crowd_common
require %appGame.wtoai.wto_ai_perceive_common

[never_inline]
def private wto_friendly_retreat_dir(world : WtoWorldSnap const&; army : int;
                                     myPos, threatDir : float3) : float3
  if world.teamSpawnValid[army]
    let toSpawn = world.teamSpawnCenter[army] - myPos
    if wto_xz_len(toSpawn) > 25.0
      return wto_xz_normalize(toSpawn, -threatDir)
  return -wto_xz_normalize(threatDir, float3(1.0, 0.0, 0.0))

[never_inline]
def private wto_latch_reverse_withdraw(world : WtoWorldSnap const&; now : float; myPos, backDir : float3;
                                       lateralShift : float; var slot : WtoBotSlot&)
  let bDir = wto_xz_normalize(backDir, float3(-1.0, 0.0, 0.0))
  let lat = float3(-bDir.z, 0.0, bDir.x)
  let side = ((uint(slot.eid) & 1u) == 0u ? 1.0 : -1.0) * lateralShift
  let revDist = WTO_AI_NAV_TAC_REV_DIST_M
  var anchor = myPos + bDir * revDist + lat * side
  anchor = wto_clamp_battle_xz(anchor, world.battleCenter, world.battleRadius, 35.0)
  if !wto_terrain_point_valid(slot.army, anchor)
    anchor = myPos + bDir * max(16.0, revDist * 0.6)
  slot.tactics.withdrawAnchor = anchor
  slot.tactics.withdrawUntil = now + WTO_AI_NAV_TAC_REV_MAX_SEC
  slot.tactics.posture = WTO_POSTURE_REVERSE_WITHDRAW
  slot.tactics.moveGoal = anchor
  slot.tactics.desiredSpeedMps = slot.spec.vMaxRev
  slot.nav.ridgeWithdrawEvents++

[never_inline]
def private wto_handle_ridge_discipline(world : WtoWorldSnap const&; now : float;
                                        myPos, threatDir : float3; var slot : WtoBotSlot&) : bool
  assume tac = slot.tactics
  let backDir = wto_friendly_retreat_dir(world, slot.army, myPos, threatDir)
  if now < tac.withdrawUntil
    if wto_xz_dist_sq(myPos, tac.withdrawAnchor) > 36.0
      tac.posture = WTO_POSTURE_REVERSE_WITHDRAW
      tac.moveGoal = tac.withdrawAnchor
      tac.desiredSpeedMps = slot.spec.vMaxRev
      return true
    tac.withdrawUntil = -100.0
  let onRidge = wto_terrain_is_exposed_ridge(myPos, threatDir, backDir)
  if !onRidge
    tac.onExposedRidge = false
    return false
  if !tac.onExposedRidge
    tac.onExposedRidge = true
    tac.ridgeEnterAt = now
    tac.ridgeShotsStart = slot.fire.shotCount
  let shotsOnRidge = slot.fire.shotCount - tac.ridgeShotsStart
  let dwellSec = now - tac.ridgeEnterAt
  let mustLeave = (shotsOnRidge >= WTO_AI_TERRAIN_RIDGE_MAX_SHOTS ||
    dwellSec >= WTO_AI_TERRAIN_RIDGE_MAX_DWELL_SEC || slot.fire.pitchBlocked)
  if mustLeave && slot.spec.vMaxRev >= 1.6
    tac.onExposedRidge = false
    wto_latch_reverse_withdraw(world, now, myPos, backDir, 16.0, slot)
    return true
  // Brief ridge snipe window: hold before the cliff edge; never advance toward the drop-off!
  tac.posture = WTO_POSTURE_ENGAGE_HALT
  tac.moveGoal = myPos
  tac.desiredSpeedMps = 0.0
  return true

[never_inline]
def private wto_handle_crippled_or_spaa(world : WtoWorldSnap const&; now : float;
                                        myPos, hullFwd, threatDir : float3;
                                        isBurn : bool; var slot : WtoBotSlot&) : bool
  assume tac = slot.tactics
  assume p = slot.perceive
  tac.spaaYieldAir = slot.spec.role == WTO_ROLE_SPAA && p.hasClearLos && p.targetIsAir
  if tac.spaaYieldAir
    tac.posture = WTO_POSTURE_ENGAGE_HALT
    tac.moveGoal = myPos
    tac.desiredSpeedMps = 0.0
    return true
  let crippled = isBurn || slot.fire.gunDamaged
  let spaaThreatened = (slot.spec.role == WTO_ROLE_SPAA && p.hasClearLos && !p.targetIsAir &&
    wto_xz_dist_sq(myPos, p.knownPos) < wto_sq(380.0))
  if !crippled && !spaaThreatened
    return false
  let backDir = wto_friendly_retreat_dir(world, slot.army, myPos, threatDir)
  let enemyInFront = p.hasClearLos && dot(threatDir, hullFwd) > -0.2
  if enemyInFront && slot.spec.vMaxRev >= 2.0
    if now >= tac.withdrawUntil
      wto_latch_reverse_withdraw(world, now, myPos, backDir, 12.0, slot)
    else
      tac.posture = WTO_POSTURE_REVERSE_WITHDRAW
      tac.moveGoal = tac.withdrawAnchor
      tac.desiredSpeedMps = slot.spec.vMaxRev
    return true
  var retGoal = wto_clamp_battle_xz(myPos + backDir * 85.0, world.battleCenter, world.battleRadius, 40.0)
  let _valid = wto_terrain_point_valid(slot.army, retGoal)
  tac.posture = WTO_POSTURE_RETREAT
  tac.moveGoal = retGoal
  tac.desiredSpeedMps = slot.spec.vMaxFwd
  return true

[never_inline]
def private wto_handle_dispersion(world : WtoWorldSnap const&; now : float;
                                  myPos, threatDir : float3; var slot : WtoBotSlot&;
                                  var crowdSummary : WtoCrowdSummary&) : bool
  assume tac = slot.tactics
  if slot.fire.settleHoldSec > 0.08 && slot.perceive.hasClearLos
    return false
  if now < tac.disperseUntil && wto_xz_dist_sq(myPos, tac.disperseGoal) > 25.0
    tac.posture = WTO_POSTURE_DISPERSE
    tac.moveGoal = tac.disperseGoal
    tac.desiredSpeedMps = slot.spec.vMaxFwd * 0.82
    return true
  if !slot.crowd.isCrowded
    return false
  tac.disperseGoal = wto_crowd_pick_disperse_pos(world, slot.army, slot.eid, myPos, threatDir, slot.crowd)
  tac.disperseUntil = now + WTO_AI_CROWD_DISPERSE_HOLD_SEC
  tac.posture = WTO_POSTURE_DISPERSE
  tac.moveGoal = tac.disperseGoal
  tac.desiredSpeedMps = slot.spec.vMaxFwd * 0.85
  crowdSummary.disperseEvents++
  return true

[never_inline]
def private wto_handle_combat_or_march(world : WtoWorldSnap const&; now : float;
                                       myPos, threatDir : float3; var slot : WtoBotSlot&)
  assume tac = slot.tactics
  assume p = slot.perceive
  let baseGoal = slot.order.valid ? slot.order.goalPos : world.battleCenter
  if p.hasClearLos && !!p.targetEid && !p.targetIsAir
    let dist = sqrt(wto_xz_dist_sq(myPos, p.knownPos))
    // Shoot-and-scoot: back into cover during reload when medium-close and reverse gear is capable.
    if slot.fire.reloading && dist < 520.0 && slot.spec.vMaxRev >= 2.2 && slot.nav.rearClearM > 8.0
      if now >= tac.peekUntil && now >= tac.peekCooldownUntil
        let backDir = wto_friendly_retreat_dir(world, slot.army, myPos, threatDir)
        tac.peekHomePos = myPos + backDir * 15.0
        tac.peekUntil = now + 3.6
        tac.peekCooldownUntil = now + WTO_AI_TACTICS_PEEK_COOLDOWN_SEC + 3.6
      if now < tac.peekUntil
        tac.posture = WTO_POSTURE_PEEK_BACK
        tac.moveGoal = tac.peekHomePos
        tac.desiredSpeedMps = slot.spec.vMaxRev
        return
    // Gun ready: respect task order's maxStopRangeM so assault/flank bots keep advancing!
    let stopLimit = slot.order.valid ? slot.order.maxStopRangeM : WTO_AI_FC_MAX_RANGE_M
    if !slot.fire.reloading && dist <= min(WTO_AI_FC_MAX_RANGE_M, stopLimit)
      if !slot.spec.hasVertStab || dist > 420.0 || slot.spec.isLimitedTraverse
        tac.posture = WTO_POSTURE_ENGAGE_HALT
        tac.moveGoal = myPos
        tac.desiredSpeedMps = 0.0
        return
      // Two-plane stabilized tank at medium/close range: smooth low-speed tactical creep/flank!
      let lat = float3(-threatDir.z, 0.0, threatDir.x)
      let flankSign = (uint(slot.eid) & 1u) == 0u ? 1.0 : -1.0
      let engageGoal = dist > 165.0 ? (myPos + threatDir * 35.0 + lat * (flankSign * 22.0)) : (myPos + lat * (flankSign * 30.0))
      tac.posture = WTO_POSTURE_MARCH
      tac.moveGoal = wto_clamp_battle_xz(engageGoal, world.battleCenter, world.battleRadius, 35.0)
      tac.desiredSpeedMps = WTO_AI_FC_STAB_CREEP_MPS
      return

  var marchGoal = baseGoal
  if !p.hasClearLos && wto_xz_dist_sq(myPos, baseGoal) > 6400.0
    var huntPos = baseGoal
    if slot.spec.role != WTO_ROLE_SPAA && wto_perceive_pick_hunt_pos(world, slot.army, slot.eid, myPos, now, huntPos)
      marchGoal = huntPos
  tac.posture = WTO_POSTURE_MARCH
  tac.moveGoal = marchGoal
  let distGoal = sqrt(wto_xz_dist_sq(myPos, marchGoal))
  if distGoal <= 8.0
    tac.posture = WTO_POSTURE_ENGAGE_HALT
    tac.desiredSpeedMps = 0.0
  else
    let capScale = slot.order.cautious ? 0.72 : 0.96
    tac.desiredSpeedMps = distGoal < 24.0 ? min(slot.spec.vMaxFwd * 0.55, 6.0) : (slot.spec.vMaxFwd * capScale)

[never_inline]
def public wto_tactics_update(var world : WtoWorldSnap&; now, dt : float;
                              myPos, hullFwd : float3; isBurn : bool;
                              var slot : WtoBotSlot&; var crowdSummary : WtoCrowdSummary&)
  if !WTO_AI_LAYER_TACTICS
    slot.tactics.posture = WTO_POSTURE_MARCH
    slot.tactics.moveGoal = slot.order.valid ? slot.order.goalPos : myPos
    slot.tactics.desiredSpeedMps = slot.spec.vMaxFwd * 0.9
    return
  wto_perceive_update(world, now, dt, myPos, hullFwd, slot)
  let fallbackGoal = slot.order.valid ? slot.order.goalPos : world.battleCenter
  let threatRef = !!slot.perceive.targetEid ? slot.perceive.knownPos : fallbackGoal
  let threatDir = wto_xz_normalize(threatRef - myPos, wto_xz_normalize(hullFwd, float3(1.0, 0.0, 0.0)))
  if wto_handle_crippled_or_spaa(world, now, myPos, hullFwd, threatDir, isBurn, slot)
    return
  if wto_handle_ridge_discipline(world, now, myPos, threatDir, slot)
    return
  if wto_handle_dispersion(world, now, myPos, threatDir, slot, crowdSummary)
    return
  wto_handle_combat_or_march(world, now, myPos, threatDir, slot)
