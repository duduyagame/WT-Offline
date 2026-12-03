function getWtoSelectedSlot() {
  return require("nestdb").ndbTryRead(["wto", "activeBattle"])?.selectedSlot
}

function getDisabledSlotsMask() {
  let mask = getNativeDisabledSlotsMask()
  let selected = getWtoSelectedSlot()
  return selected == null ? mask : mask | ~(1 << selected.idInCountry)
}

let isSpareAircraftInSlot = @(idInCountry) is_bit_set(getSpareSlotsMask(), idInCountry)

function getDailyFreeSparesLeftCount() {
  let { ndbTryRead } = require("nestdb")
  let limit = ndbTryRead(["wto", "activeBattle"])?.dailyFreeSparesLeft
  if (limit == null)
    return getNumFreeSparesPerDay() - getNumFreeSparesUsed()
  let used = ndbTryRead(["wto", "battleLog", "dailyFreeSparesUsed"]) ?? 0
  return max(0, limit - used)
}
