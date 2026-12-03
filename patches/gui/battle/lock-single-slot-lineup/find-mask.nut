let isSpareAircraftInSlot = @(idInCountry) is_bit_set(getSpareSlotsMask(), idInCountry)

let getDailyFreeSparesLeftCount = @() getNumFreeSparesPerDay() - getNumFreeSparesUsed()
