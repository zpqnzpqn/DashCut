import Foundation

/// Verified constants from the Kaohsiung City Police Department traffic violation reporting portal
/// (`https://policemail.kcg.gov.tw/Mail.aspx`).
public enum KaohsiungCatalog: Sendable {

    /// All 38 administrative districts of Kaohsiung City.
    public static let districts: [String] = [
        "三民區",
        "左營區",
        "新興區",
        "前金區",
        "苓雅區",
        "鼓山區",
        "鳳山區",
        "前鎮區",
        "小港區",
        "楠梓區",
        "鹽埕區",
        "仁武區",
        "大社區",
        "鳥松區",
        "大樹區",
        "大寮區",
        "林園區",
        "岡山區",
        "橋頭區",
        "梓官區",
        "燕巢區",
        "彌陀區",
        "永安區",
        "路竹區",
        "湖內區",
        "茄萣區",
        "阿蓮區",
        "田寮區",
        "旗山區",
        "美濃區",
        "內門區",
        "杉林區",
        "甲仙區",
        "六龜區",
        "茂林區",
        "桃源區",
        "那瑪夏區",
        "旗津區"
    ]

    /// All 40 precinct / violation area options (`三民一分局`, `三民二分局`, followed by all 38 districts).
    public static let precinctAreas: [String] = [
        "三民一分局",
        "三民二分局"
    ] + districts

    /// All 18 verified violation event categories (`ContentPlaceHolder1_ddlViolationEventCategory`).
    public static let violationCategories: [ViolationCategoryOption] = [
        ViolationCategoryOption(code: "147", title: "駕駛人違規裝載(第30條)"),
        ViolationCategoryOption(code: "148", title: "車輛物件不穩妥或脫落(第30條之1)"),
        ViolationCategoryOption(code: "149", title: "駕駛人不當行為(第31條、第31條之1)"),
        ViolationCategoryOption(code: "150", title: "高、快速公路不當駕駛及裝載(第33條)"),
        ViolationCategoryOption(code: "151", title: "高、快速公路人員及車輛管制(第33條)"),
        ViolationCategoryOption(code: "152", title: "高、快速公路人員及車輛管制(第92條)"),
        ViolationCategoryOption(code: "153", title: "不當駕駛行為(燈光)(第42條)"),
        ViolationCategoryOption(code: "154", title: "不當駕駛行為(危險駕車)(第43條)"),
        ViolationCategoryOption(code: "155", title: "不當駕駛行為(停讓行人)(第44條)"),
        ViolationCategoryOption(code: "156", title: "不當駕駛行為(車道 、避讓)(第45條)"),
        ViolationCategoryOption(code: "157", title: "不當駕駛行為(超車)(第47條)"),
        ViolationCategoryOption(code: "158", title: "不當駕駛行為(轉彎、變換車道)(第48條)"),
        ViolationCategoryOption(code: "159", title: "不當駕駛行為(迴車)(第49條)"),
        ViolationCategoryOption(code: "161", title: "不當駕駛行為(闖紅燈)(第53條、第53條之1)"),
        ViolationCategoryOption(code: "162", title: "不當駕駛行為(闖平交道)(第54條)"),
        ViolationCategoryOption(code: "163", title: "不當駕駛行為(第60條)"),
        ViolationCategoryOption(code: "164", title: "違規臨時停車(第55條)"),
        ViolationCategoryOption(code: "165", title: "違規停車(特定地點)(第56條)")
    ]
}
