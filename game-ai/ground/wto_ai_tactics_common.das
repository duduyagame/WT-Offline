// Per-bot hull state machine: arbitrates safety, ridge withdrawal, ongoing short-halt budget,
// crowd dispersion, and distance-tier x task-order movement/shooting (MARCH, RUN_AND_GUN,
// PREAIM, SHORT_HALT, RELOAD_ADVANCE). Every state transition logs its reason.
options indenting = 2
options no_global_heap = true
module wto_ai_tactics_common shared

require ecs
require math
require %appGame.wtoai.wto_ai_config_common
require %appGame.wtoai.wto_ai_math_common
require %appGame.wtoai.wto_ai_order_common
require %appGame.wtoai.wto_ai_combat_types_common
require %appGame.wtoai.wto_ai_types_common
require %appGame.wtoai.wto_ai_terrain_common
require %appGame.wtoai.wto_ai_crowd_common

[never_inline]
def private wto_sm_set_state(now : float; newState : int; goalPos : float3; speedMps : float;
                             reason : string; distXZ : float; var slot : WtoBotSlot&)
  assume tac = slot.tactics
  if tac.state != newState
    if WTO_AI_DIAG_TELEMETRY
      print("WTO_AI|STATE|t={now}|eid={uint(slot.eid)}|from={tac.state}|to={newState}|reason={reason}|dist={distXZ}|v={slot.drive.lastVFwd}\n")
    tac.state = newState
    tac.stateEnteredAt = now
    if newState == WTO_STATE_SHORT_HALT
      tac.haltEnterAt = now
      tac.haltStartShots = slot.fire.shotCount
  tac.moveGoal = goalPos
  tac.desiredSpeedMps = speedMps

[never_inline]
def private wto_friendly_retreat_dir(world : WtoWorldSnap const&; army : int;
                                     myPos, threatDir : float3) : float3
  if world.teamSpawnValid[army]
    let toSpawn = wto_xz_normalize(world.teamSpawnCenter[army] - myPos, -threatDir)
    let blended = toSpawn * 0.65 - threatDir * 0.35
    return wto_xz_normalize(blended, toSpawn)
  return wto_xz_normalize(-threatDir, float3(1.0, 0.0, 0.0))

[never_inline]
def private wto_sm_handle_safety_or_spaa(world : WtoWorldSnap const&; now : float;
                                         myPos, threatDir : float3; isBurn : bool;
                                         distXZ : float; var slot : WtoBotSlot&) : bool
  assume tac = slot.tactics
  assume p = slot.perceive
  tac.spaaYieldAir = false
  if slot.spec.role == WTO_ROLE_SPAA
    if p.hasClearLos && p.targetIsAir && !!p.targetEid
      tac.spaaYieldAir = true
      wto_sm_set_state(now, WTO_STATE_MARCH, myPos, 0.0, "spaa_air_engage", distXZ, slot)
      return true
    if p.hasClearLos && !p.targetIsAir && !!p.targetEid && distXZ < 220.0
      let backDir = wto_friendly_retreat_dir(world, slot.army, myPos, threatDir)
      let goal = wto_clamp_battle_xz(myPos + backDir * 70.0, world.battleCenter, world.battleRadius, 40.0)
      wto_sm_set_state(now, WTO_STATE_DISABLED, goal, slot.spec.vMaxFwd, "spaa_evade_tank", distXZ, slot)
      return true
  if slot.fire.gunDamaged || isBurn
    let backDir = wto_friendly_retreat_dir(world, slot.army, myPos, threatDir)
    let goal = wto_clamp_battle_xz(myPos + backDir * 75.0, world.battleCenter, world.battleRadius, 40.0)
    wto_sm_set_state(now, WTO_STATE_DISABLED, goal, slot.spec.vMaxFwd, slot.fire.gunDamaged ? "gun_damaged" : "burning", distXZ, slot)
    return true
  return false

[never_inline]
def private wto_sm_handle_ridge(world : WtoWorldSnap const&; now : float;
                                myPos, threatDir : float3; distXZ : float;
                                var slot : WtoBotSlot&) : bool
  assume tac = slot.tactics
  if now < tac.withdrawUntil
    wto_sm_set_state(now, WTO_STATE_RIDGE_WITHDRAW, tac.withdrawAnchor, max(2.2, slot.spec.vMaxRev), "ridge_hold", distXZ, slot)
    return true
  let backDir = wto_friendly_retreat_dir(world, slot.army, myPos, threatDir)
  let exposed = wto_terrain_is_exposed_ridge(myPos, threatDir, backDir)
  if !exposed
    tac.onExposedRidge = false
    return false
  if !tac.onExposedRidge
    tac.onExposedRidge = true
    tac.ridgeEnterAt = now
    tac.ridgeShotsStart = slot.fire.shotCount
  let dwellOver = (now - tac.ridgeEnterAt) >= WTO_AI_TERRAIN_RIDGE_MAX_DWELL_SEC
  let shotsOver = (slot.fire.shotCount - tac.ridgeShotsStart) >= WTO_AI_TERRAIN_RIDGE_MAX_SHOTS
  if dwellOver || shotsOver || slot.fire.pitchBlocked
    let lat = float3(-backDir.z, 0.0, backDir.x)
    let side = (uint(slot.eid) & 1u) == 0u ? 1.0 : -1.0
    var anc = myPos + backDir * WTO_AI_NAV_TAC_REV_DIST_M + lat * (side * 16.0)
    anc = wto_clamp_battle_xz(anc, world.battleCenter, world.battleRadius, 40.0)
    tac.withdrawAnchor = anc
    tac.withdrawUntil = now + WTO_AI_NAV_TAC_REV_MAX_SEC
    tac.onExposedRidge = false
    slot.nav.ridgeWithdrawEvents++
    wto_sm_set_state(now, WTO_STATE_RIDGE_WITHDRAW, anc, max(2.2, slot.spec.vMaxRev), "ridge_withdraw", distXZ, slot)
    return true
  return false

[never_inline]
def private wto_sm_continue_short_halt(now : float; myPos : float3; hasGroundTgt : bool;
                                       distXZ : float; var slot : WtoBotSlot&) : bool
  assume tac = slot.tactics
  if tac.state != WTO_STATE_SHORT_HALT
    return false
  if slot.fire.shotCount > tac.haltStartShots || slot.fire.reloading
    return false
  if !hasGroundTgt || distXZ > WTO_AI_FC_MAX_RANGE_M
    return false
  let maxStop = slot.order.valid ? slot.order.maxStopRangeM : WTO_AI_FC_MAX_RANGE_M
  if distXZ > maxStop
    return false
  if distXZ > WTO_AI_FC_LONG_RANGE_M && (slot.perceive.goodLosSec < WTO_AI_FC_LONG_WINDOW_SEC || slot.perceive.visiblePointCount < 2)
    return false
  if (now - tac.haltEnterAt) >= WTO_AI_SM_SHORT_HALT_MAX_SEC
    tac.shortHaltCooldownUntil = now + WTO_AI_SM_SHORT_HALT_COOLDOWN_SEC
    return false
  wto_sm_set_state(now, WTO_STATE_SHORT_HALT, myPos, 0.0, "halt_continue", distXZ, slot)
  return true

[never_inline]
def private wto_sm_handle_dispersion(world : WtoWorldSnap const&; now : float;
                                     myPos, threatDir : float3; distXZ : float;
                                     var slot : WtoBotSlot&; var crowdSummary : WtoCrowdSummary&) : bool
  assume tac = slot.tactics
  if distXZ <= WTO_AI_FC_CLOSE_RANGE_M
    return false
  if now < tac.disperseUntil && wto_xz_dist_sq(myPos, tac.disperseGoal) > 25.0
    wto_sm_set_state(now, WTO_STATE_DISPERSE, tac.disperseGoal, slot.spec.vMaxFwd * 0.85, "disperse_hold", distXZ, slot)
    return true
  if !slot.crowd.isCrowded
    return false
  tac.disperseGoal = wto_crowd_pick_disperse_pos(world, slot.army, slot.eid, myPos, threatDir, slot.crowd)
  tac.disperseUntil = now + WTO_AI_CROWD_DISPERSE_HOLD_SEC
  crowdSummary.disperseEvents++
  wto_sm_set_state(now, WTO_STATE_DISPERSE, tac.disperseGoal, slot.spec.vMaxFwd * 0.85, "disperse_start", distXZ, slot)
  return true

[never_inline]
def private wto_sm_march_speed(slot : WtoBotSlot const&; distGoal : float) : float
  if distGoal <= 8.0
    return 0.0
  let capScale = slot.order.cautious ? 0.78 : 0.98
  return distGoal < 24.0 ? min(slot.spec.vMaxFwd * 0.55, 6.0) : (slot.spec.vMaxFwd * capScale)

[never_inline]
def private wto_sm_handle_combat(now : float; myPos, baseGoal : float3;
                                 distXZ, distGoal : float; var slot : WtoBotSlot&) : bool
  assume tac = slot.tactics
  assume fc = slot.fire
  let marchSpd = wto_sm_march_speed(slot, distGoal)
  if fc.reloading
    if wto_order_is_offensive(slot.order.role) || distGoal > 35.0
      wto_sm_set_state(now, WTO_STATE_RELOAD_ADVANCE, baseGoal, max(marchSpd, slot.spec.vMaxFwd * 0.85), "reload_push", distXZ, slot)
      return true
    return false
  if distXZ <= WTO_AI_FC_CLOSE_RANGE_M
    let closeSpd = slot.spec.hasVertStab ? (slot.spec.vMaxFwd * 0.92) : min(slot.spec.vMaxFwd * 0.65, WTO_AI_FC_MID_SLOW_MAX_MPS)
    wto_sm_set_state(now, WTO_STATE_RUN_AND_GUN, baseGoal, max(2.5, closeSpd), "close_run_gun", distXZ, slot)
    return true
  let urgentPush = slot.order.urgency == WTO_URGENCY_HIGH || distGoal > 130.0
  if distXZ <= WTO_AI_FC_MID_RANGE_M && urgentPush
    let slowCap = min(slot.spec.vMaxFwd * WTO_AI_FC_MID_SLOW_RATIO, WTO_AI_FC_MID_SLOW_MAX_MPS)
    wto_sm_set_state(now, WTO_STATE_RUN_AND_GUN, baseGoal, max(2.2, slowCap), "mid_slow_fire", distXZ, slot)
    return true
  let maxStop = slot.order.valid ? slot.order.maxStopRangeM : WTO_AI_FC_MAX_RANGE_M
  if distXZ > maxStop || distXZ > WTO_AI_FC_MAX_RANGE_M
    return false
  if distXZ > WTO_AI_FC_LONG_RANGE_M && (slot.perceive.goodLosSec < WTO_AI_FC_LONG_WINDOW_SEC || slot.perceive.visiblePointCount < 2)
    return false
  if now < tac.shortHaltCooldownUntil
    return false
  let aimReady = fc.gunReady && (fc.lastAimErrDeg <= WTO_AI_SM_PREAIM_DEG || slot.spec.isLimitedTraverse)
  if !aimReady
    wto_sm_set_state(now, WTO_STATE_PREAIM, baseGoal, marchSpd, "preaim_move", distXZ, slot)
    return true
  wto_sm_set_state(now, WTO_STATE_SHORT_HALT, myPos, 0.0, "short_halt_ready", distXZ, slot)
  return true

[never_inline]
def public wto_tactics_update(world : WtoWorldSnap const&; now : float;
                              myPos, hullFwd : float3; isBurn : bool;
                              var slot : WtoBotSlot&; var crowdSummary : WtoCrowdSummary&)
  let baseGoal = slot.order.valid ? slot.order.goalPos : world.battleCenter
  let distGoal = sqrt(wto_xz_dist_sq(myPos, baseGoal))
  if !WTO_AI_LAYER_TACTICS
    wto_sm_set_state(now, WTO_STATE_MARCH, slot.order.valid ? slot.order.goalPos : myPos, slot.spec.vMaxFwd * 0.9, "layer_off", 9999.0, slot)
    return
  assume p = slot.perceive
  let hasGroundTgt = p.hasClearLos && !!p.targetEid && !p.targetIsAir
  let distXZ = hasGroundTgt ? sqrt(wto_xz_dist_sq(myPos, p.knownPos)) : 9999.0
  let threatRef = !!p.targetEid ? p.knownPos : baseGoal
  let threatDir = wto_xz_normalize(threatRef - myPos, wto_xz_normalize(hullFwd, float3(1.0, 0.0, 0.0)))
  if wto_sm_handle_safety_or_spaa(world, now, myPos, threatDir, isBurn, distXZ, slot)
    return
  if wto_sm_handle_ridge(world, now, myPos, threatDir, distXZ, slot)
    return
  if wto_sm_continue_short_halt(now, myPos, hasGroundTgt, distXZ, slot)
    return
  if wto_sm_handle_dispersion(world, now, myPos, threatDir, distXZ, slot, crowdSummary)
    return
  if hasGroundTgt && wto_sm_handle_combat(now, myPos, baseGoal, distXZ, distGoal, slot)
    return
  let marchSpd = wto_sm_march_speed(slot, distGoal)
  let marchGoal = distGoal <= 8.0 ? myPos : baseGoal
  wto_sm_set_state(now, WTO_STATE_MARCH, marchGoal, marchSpd, "march_task", distXZ, slot)
