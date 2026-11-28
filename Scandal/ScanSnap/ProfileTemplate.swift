import Foundation

/// The profile we add to the scanner for this device: ScanSnap Home's default "auto" document
/// profile, taken from a scanner export (via github.com/elte0/scansnack, MIT licensed).
/// The scanner only needs it to exist; the actual scan settings are sent with every scan.
enum ProfileTemplate {
    static func make() -> [String: Any] {
        let object = try? JSONSerialization.jsonObject(with: Data(json.utf8))
        return object as? [String: Any] ?? [:]
    }

    private static let json = """
{
  "classification_type": 6,
  "color_id": 1,
  "disp_order": 1,
  "feed": "normal",
  "feed_select": [
    "normal",
    "continuous",
    "manual"
  ],
  "host_address": "",
  "icon_id": 1,
  "isScanSnapCloud": false,
  "operate_limit": 0,
  "prof_desc": "",
  "prof_id": "",
  "prof_name": "Scandal",
  "prof_revision": 0,
  "prof_type": 0,
  "scan_info": [
    {
      "color_mode": "auto",
      "color_mode_select": [
        "auto",
        "color",
        "gray",
        "monochrome"
      ],
      "doc_type": "document",
      "long_page": true,
      "paper_handling": "both",
      "paper_handling_select": [
        "both",
        "single"
      ],
      "resolution": "auto",
      "resolution_select": [
        "auto",
        "normal",
        "fine",
        "superfine",
        "excellent"
      ],
      "service_name": ""
    },
    {
      "color_mode": "auto",
      "color_mode_select": [
        "auto",
        "color",
        "gray",
        "monochrome"
      ],
      "doc_type": "card",
      "long_page": true,
      "paper_handling": "both",
      "paper_handling_select": [
        "both",
        "single"
      ],
      "resolution": "auto",
      "resolution_select": [
        "auto",
        "normal",
        "fine",
        "superfine",
        "excellent"
      ],
      "service_name": ""
    },
    {
      "color_mode": "auto",
      "color_mode_select": [
        "auto",
        "color",
        "gray",
        "monochrome"
      ],
      "doc_type": "receipt",
      "long_page": true,
      "paper_handling": "single",
      "paper_handling_select": [
        "both",
        "single"
      ],
      "resolution": "auto",
      "resolution_select": [
        "auto",
        "normal",
        "fine",
        "superfine",
        "excellent"
      ],
      "service_name": ""
    },
    {
      "color_mode": "auto",
      "color_mode_select": [
        "auto",
        "color",
        "gray"
      ],
      "doc_type": "photo",
      "long_page": true,
      "paper_handling": "both",
      "paper_handling_select": [
        "both",
        "single"
      ],
      "resolution": "auto",
      "resolution_select": [
        "auto",
        "normal",
        "fine",
        "superfine",
        "excellent"
      ],
      "service_name": ""
    }
  ],
  "scan_limit": 0,
  "sdk_prof": 0,
  "use_default": false,
  "user_id": "",
  "user_name": ""
}
"""
}
