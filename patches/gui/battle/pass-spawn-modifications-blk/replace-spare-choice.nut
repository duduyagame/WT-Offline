  // null: not a WTOffline backup spawn. Empty string: no usable backup.
  function getWtoSpareSource(requestData) {
    let { ndbTryRead } = require("nestdb")
    let battle = ndbTryRead(["wto", "activeBattle"])
    if (battle?.dailyFreeSparesLeft == null || requestData == null)
      return null

    let { name, idInCountry } = requestData
    // The LocalMP host does not always set the stock spare mask. Also check the
    // confirmed local lives, without counting an intact vehicle left on the airfield.
    let lives = ndbTryRead(["wto", "battleLog", "lives"]) ?? []
    let lostUnit = lives.findvalue(@(life) life.unit == name && life.died) != null
    if (!lostUnit && (!isSpareAircraftInSlot(idInCountry)
      || lives.findvalue(@(life) life.unit == name) == null))
      return null
    if (hasDailyFreeSpares())
      return "daily"
    let spent = ndbTryRead(["wto", "battleLog", "vehicleSparesUsed", name]) ?? 0
    if ((battle.vehicleSpares?[name] ?? 0) > spent)
      return "vehicle"
    let unit = getAircraftByName(name)
    return unit != null && getUniversalSparesForUnit(unit).len() > 0 ? "item" : ""
  }

  function openRespawnSpareWndIfNeeded(requestData) {
    let source = this.getWtoSpareSource(requestData)
    let uid = requestData.spareUid
    if (source == "") {
      showInfoMsgBox(loc("crew_not_available"), "crew_not_available")
      return true
    }
    if (source == "vehicle") {
      this.universalSpareUidForRespawn = ""
      requestData.spareUid = ""
      return false
    }
    if ((source == null && uid != "") || (source == "daily" && uid == DAILY_FREE_SPARE_UID)
      || (source == "item" && uid != "" && uid != DAILY_FREE_SPARE_UID))
      return false

    let crew = this.getCurCrew()
    if (crew == null)
      return false

    let unit = getAircraftByName(requestData.name)
    let canUseOnlyDailySpares = source == "daily" || (source == null && canUseOnlyDailyFreeSpares(crew.idInCountry))
    if (source == null && !canUseOnlyDailySpares && !isRespawnWithUniversalSpare(crew, unit))
      return false
