// Chassis drive actuator: translates `WtoDriveCmd` into closed-loop `VehiclePhysActor` axes
// (throttle, steering, brakes, auto-transmission) with space-aware 3-point turns, smooth
// long-distance reverse control, and dead-echo watchdog fallback to `MoveSys`.
options indenting = 2
options no_global_heap = true
module wto_ai_drive_common shared

require ecs
require math
require DagorMath
require DagorDataBlock
require DagorSystem
require Mission
require Unit
require IGroundModel
require vehicle
require %appGame.wtoai.wto_ai_config_common
require %appGame.wtoai.wto_ai_math_common
require %appGame.wtoai.wto_ai_types_common

[never_inline]
def public wto_drive_prepare_unit(unitMissionName : string)
  if empty(unitMissionName)
    return
  using() <| $(var blk : DataBlock)
    add(blk, "object", unitMissionName)
    add(blk, "avoidObstacles", false)
    add(blk, "movementTraceRI", true)
    add(blk, "destroyRIByCollision", true)
    call_mission_action("unitSetProperties", blk)

[never_inline]
def public wto_drive_apply_movesys(var unit : Unit?; cmd : WtoDriveCmd const&)
  if unit == null || !cmd.valid
    return
  let gm = as_gm(unit)
  if gm == null || gm.moveSys == null
    return
  if cmd.mode == WTO_DRIVE_HALT || cmd.speedMps <= 0.05
    set_destination_way_point(unit, "HALT", unit.unitTm, 0.0)
    return
  var tm = unit.unitTm
  tm[3] = cmd.targetPos
  let dir = wto_xz_normalize(cmd.desiredDir, float3(1.0, 0.0, 0.0))
  tm[0] = cmd.mode == WTO_DRIVE_REVERSE ? -dir : dir
  tm[1] = float3(0.0, 1.0, 0.0)
  tm[2] = float3(-tm[0].z, 0.0, tm[0].x)
  set_destination_way_point(unit, "MOVE_TO_STRAIGHT", tm, cmd.speedMps)

[never_inline]
def private wto_set_phys_axes(var actor : VehiclePhysActor&; thr, str, brk, handBrk : float)
  actor.phys.producedCT |> ground_control_state_setAutomaticTransmission(true)
  actor.phys.producedCT |> ground_control_state_setCruiseControl(int8(0))
  actor.phys.producedCT |> ground_control_state_setAxisValue(EGroundControlAxis.GCA_THROTTLE, clamp(thr, -1.0, 1.0))
  actor.phys.producedCT |> ground_control_state_setAxisValue(EGroundControlAxis.GCA_STEERING, clamp(str, -1.0, 1.0))
  actor.phys.producedCT |> ground_control_state_setAxisValue(EGroundControlAxis.GCA_BRAKE_LEFT, clamp(brk, 0.0, 1.0))
  actor.phys.producedCT |> ground_control_state_setAxisValue(EGroundControlAxis.GCA_BRAKE_RIGHT, clamp(brk, 0.0, 1.0))
  actor.phys.producedCT |> ground_control_state_setAxisValue(EGroundControlAxis.GCA_CLUTCH, 0.0)
  actor.phys.producedCT |> ground_control_state_setAxisValue(EGroundControlAxis.GCA_HAND_BRAKE, clamp(handBrk, 0.0, 1.0))

[never_inline]
def private wto_check_echo_watchdog(unitMissionName : string; var gm : IGroundModel?;
                                    var actor : VehiclePhysActor&; dt : float; var slot : WtoBotSlot&) : bool
  assume st = slot.drive
  let appThr = ground_control_state_getAxisValue(actor.phys.appliedCT, EGroundControlAxis.GCA_THROTTLE)
  let appStr = ground_control_state_getAxisValue(actor.phys.appliedCT, EGroundControlAxis.GCA_STEERING)
  let wanted = abs(st.prevThr) >= 0.35 || abs(st.prevStr) >= 0.45
  let echoed = abs(appThr) >= 0.05 || abs(appStr) >= 0.05
  if wanted && !echoed
    st.deadEchoSec += clamp(dt, 0.0, 0.15)
    if st.deadEchoSec >= WTO_AI_NAV_DEAD_ECHO_SEC
      wto_set_phys_axes(actor, 0.0, 0.0, 0.0, 0.0)
      if gm != null && gm.moveSys != null
        gm.moveSys.inactive = false
      st.routeBOwned = false
      st.routeAFallback = true
      print("WTO_AI|PHYS_FALLBACK|actor={unitMissionName}|eid={uint(slot.eid)}\n")
      return false
  else
    st.deadEchoSec = 0.0
  return true

[never_inline]
def private wto_compute_pivot_axes(cmd : WtoDriveCmd const&; spec : WtoVehicleSpec const&;
                                   fwd, left : float3; vFwd, omega : float;
                                   var outThr, outStr, outBrk : float&)
  let wish = wto_xz_normalize(cmd.desiredDir, fwd)
  let errRad = atan2(dot(wish, left), dot(wish, fwd))
  let turnSign = errRad >= 0.0 ? 1.0 : -1.0
  if abs(vFwd) > 3.6
    outThr = vFwd > 0.0 ? -0.9 : 0.9
    outBrk = 1.0
    outStr = turnSign * WTO_AI_NAV_STEER_SIGN
    return
  let frontRoom = cmd.frontClearM >= spec.halfLen + 2.4
  if spec.canPivot && cmd.frontClearM >= spec.halfLen + 1.2 && cmd.rearClearM >= spec.halfLen + 1.0 && abs(omega) >= 0.22
    outThr = 0.0
    outStr = clamp(turnSign - omega * 0.35, -1.0, 1.0) * WTO_AI_NAV_STEER_SIGN
    return
  if frontRoom
    outThr = vFwd < 1.9 ? 0.72 : 0.42
    outStr = (vFwd < 1.4 && abs(omega) < 0.22 ? 0.35 : 1.0) * turnSign * WTO_AI_NAV_STEER_SIGN
  else
    // Tight front obstacle: execute clean 3-point reverse turn instead of ramming the wall!
    outThr = vFwd > -1.7 ? -0.78 : -0.48
    outStr = -(vFwd > -1.2 && abs(omega) < 0.22 ? 0.35 : 1.0) * turnSign * WTO_AI_NAV_STEER_SIGN

[never_inline]
def private wto_compute_reverse_axes(cmd : WtoDriveCmd const&; spec : WtoVehicleSpec const&;
                                     fwd, left : float3; vFwd, omega : float;
                                     var outThr, outStr, outBrk, outHand : float&)
  if cmd.rearClearM < 2.1
    outThr = 0.0
    outBrk = 1.0
    outHand = 1.0
    return
  if vFwd > 0.30
    outThr = -1.0
    outBrk = 1.0
    return
  let rear = -fwd
  let wishRear = wto_xz_normalize(cmd.desiredDir, rear)
  // Coordinate-free signed rear angle: >0 means desired rear travel lies toward hull LEFT (+Z).
  let rearErr = atan2(dot(wishRear, left), dot(wishRear, rear))
  outStr = clamp(rearErr * 1.45 + omega * 0.28, -1.0, 1.0) * WTO_AI_NAV_STEER_SIGN
  let maxSafeRev = min(spec.vMaxRev, sqrt(max(1.0, (cmd.rearClearM - 1.8) * 2.2)))
  let vTarget = -clamp(cmd.speedMps, 1.2, max(1.4, maxSafeRev))
  let vErr = vTarget - vFwd
  outThr = vErr < -0.15 ? clamp(-0.52 + vErr * 0.32, -1.0, -0.35) : -0.28

[never_inline]
def private wto_compute_cruise_axes(cmd : WtoDriveCmd const&; spec : WtoVehicleSpec const&;
                                    fwd, left : float3; vFwd, omega : float;
                                    var outThr, outStr, outBrk : float&)
  let wish = wto_xz_normalize(cmd.desiredDir, fwd)
  let yawErr = atan2(dot(wish, left), dot(wish, fwd))
  outStr = clamp(yawErr * 1.38 - omega * 0.28, -1.0, 1.0) * WTO_AI_NAV_STEER_SIGN
  let absErr = abs(yawErr)
  var vLimit = min(cmd.speedMps, spec.vMaxFwd)
  if absErr > 0.22
    let radiusEst = max(4.0, 14.0 / max(0.25, absErr))
    vLimit = min(vLimit, sqrt(WTO_AI_NAV_CORNER_BRAKE_ACCEL * radiusEst))
  if cmd.frontClearM < 12.0
    vLimit = min(vLimit, max(2.2, (cmd.frontClearM - 2.0) * 0.75))
  let vErr = vLimit - vFwd
  if vErr < -1.8
    outThr = 0.0
    outBrk = clamp((-vErr - 1.5) * 0.35, 0.2, 1.0)
  else
    outThr = clamp(0.32 + vErr * 0.28, 0.12, 1.0)

[never_inline]
def private wto_prepare_phys_owner(var unit : Unit?; unitMissionName : string;
                                   var gm : IGroundModel?; var actor : VehiclePhysActor&;
                                   dt : float; var slot : WtoBotSlot&) : bool
  assume st = slot.drive
  if !st.routeBOwned
    slot.spec.isTracked = actor.phys.trackWidth > 0.01
    slot.spec.canPivot = slot.spec.isTracked && actor.phys.haveSeparateBrakes
    if gm != null && gm.moveSys != null
      set_destination_way_point(unit, "HALT", unit.unitTm, 0.0)
      gm.moveSys.inactive = true
    st.routeBOwned = true
  elif gm != null && gm.moveSys != null
    gm.moveSys.inactive = true
  assume dmg = actor.phys.currentState.damageState
  if !dmg.allowMoveControl || dmg.engineReadyness <= 0.0 || dmg.driverReadyness <= 0.0 || (dmg.trackLBroken && dmg.trackRBroken)
    st.deadEchoSec = 0.0
    wto_set_phys_axes(actor, 0.0, 0.0, 1.0, 1.0)
    return false
  vehicle_actor_set_allow_move_control(actor, true)
  return wto_check_echo_watchdog(unitMissionName, gm, actor, dt, slot)

[never_inline]
def public wto_drive_step_phys(var unit : Unit?; unitMissionName : string;
                               var gm : IGroundModel?; var actor : VehiclePhysActor&;
                               dt, now : float; var slot : WtoBotSlot&)
  if unit == null || actor.physEdit == null || slot.drive.routeAFallback
    return
  if !wto_prepare_phys_owner(unit, unitMissionName, gm, actor, dt, slot)
    return
  assume st = slot.drive
  assume cmd = slot.driveCmd
  let fwd = wto_xz_normalize(unit.unitTm[0], float3(1.0, 0.0, 0.0))
  let left = float3(-fwd.z, 0.0, fwd.x)
  let curYaw = atan2(fwd.z, fwd.x)
  let vFwd = dot(vehicle_phys_getCurrentStateVelocity(actor.phys), fwd)
  st.lastVFwd = vFwd
  let age = now - st.prevYawAt
  st.omegaYawRad = (age > 1.0e-4 && age <= 0.25) ? lerp(clamp(wto_wrap_rad(curYaw - st.prevYaw) / age, -3.0, 3.0), st.omegaYawRad, 0.6) : 0.0
  st.prevYaw = curYaw
  st.prevYawAt = now

  var thr = 0.0
  var str = 0.0
  var brk = 0.0
  var hand = 0.0
  if !cmd.valid || cmd.mode == WTO_DRIVE_HALT || cmd.speedMps <= 0.05
    thr = abs(vFwd) > 0.35 ? (vFwd > 0.0 ? -1.0 : 1.0) : 0.0
    brk = 1.0
    hand = abs(vFwd) > 0.35 ? 0.0 : 1.0
  elif cmd.mode == WTO_DRIVE_PIVOT
    wto_compute_pivot_axes(cmd, slot.spec, fwd, left, vFwd, st.omegaYawRad, thr, str, brk)
  elif cmd.mode == WTO_DRIVE_REVERSE
    wto_compute_reverse_axes(cmd, slot.spec, fwd, left, vFwd, st.omegaYawRad, thr, str, brk, hand)
  else
    wto_compute_cruise_axes(cmd, slot.spec, fwd, left, vFwd, st.omegaYawRad, thr, str, brk)
  st.prevThr = thr
  st.prevStr = str
  wto_set_phys_axes(actor, thr, str, brk, hand)
