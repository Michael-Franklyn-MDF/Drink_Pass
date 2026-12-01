import {
  getCellAddress,
  getOrderOfSiblings,
  insertElementMarkupAccordingToOrderOfSiblings,
  sanitizeAttributeValue,
} from "write-excel-file/utility";

// Rows prepared with the guest-type dropdown and allowance formula.
export const TEMPLATE_ROWS = 1000;
export const GUEST_TYPES = ["Staff", "Manager"];
export const UNCAPPED = "Uncapped";

const WIDTHS = { "Full name": 28, "Staff ID": 14, Identifier: 16, Department: 22, "Guest type": 14,
  "Identifier type": 16, "Drink allowance": 16 };

// write-excel-file has no built-in dropdowns, so this feature adds Excel
// data validation lists to sheets that declare `dataValidations`.
export const dataValidationFeature = {
  files: {
    transform: {
      "xl/worksheets/sheet{id}.xml": {
        transform(xml, sheetOptions) {
          const rules = sheetOptions.dataValidations;
          if (!rules?.length) return xml;
          const attribute = (value) => sanitizeAttributeValue(value);
          const markup = `<dataValidations count="${rules.length}">${rules.map((rule) =>
            `<dataValidation type="list" allowBlank="1" showInputMessage="1" showErrorMessage="1"` +
            ` promptTitle="${attribute(rule.title)}" prompt="${attribute(rule.message)}"` +
            ` errorTitle="${attribute(rule.title)}" error="${attribute(rule.message)}" sqref="${rule.range}">` +
            `<formula1>"${rule.values.join(",")}"</formula1></dataValidation>`).join("")}</dataValidations>`;
          return insertElementMarkupAccordingToOrderOfSiblings(xml, markup,
            getOrderOfSiblings("xl/worksheets/sheet{id}.xml", "worksheet"), "worksheet");
        },
      },
    },
  },
};

/**
 * Builds the Excel guest template: a dropdown for Guest type, and a Drink
 * allowance that fills itself (the event default for staff, Uncapped for
 * managers) but can still be overwritten for an individual staff guest.
 */
export function guestTemplateSheets(columns, defaultVouchers) {
  const typeColumn = columns.indexOf("Guest type");
  const allowanceColumn = columns.indexOf("Drink allowance");
  const idColumn = columns.findIndex((column) => column === "Staff ID" || column === "Identifier");
  const header = columns.map((value) => ({
    value, fontWeight: "bold", textColor: "#ffffff", backgroundColor: "#1c1c1e", height: 22,
    alignVertical: "center",
  }));
  const rows = Array.from({ length: TEMPLATE_ROWS }, (_, index) => columns.map((_, column) => {
    if (column === allowanceColumn && typeColumn >= 0) {
      const type = getCellAddress(index + 1, typeColumn);
      return { type: "Formula",
        value: `IF(${type}="","",IF(${type}="${GUEST_TYPES[1]}","${UNCAPPED}",${defaultVouchers}))` };
    }
    // Text format keeps leading zeros in Staff IDs.
    if (column === idColumn) return { type: String, value: "", format: "@" };
    return null;
  }));
  const range = (column) =>
    `${getCellAddress(1, column)}:${getCellAddress(TEMPLATE_ROWS, column)}`;

  const guests = {
    sheet: "Guests",
    data: [header, ...rows],
    columns: columns.map((column) => ({ width: WIDTHS[column] ?? 16 })),
    stickyRowsCount: 1,
    dataValidations: typeColumn < 0 ? [] : [{
      range: range(typeColumn), values: GUEST_TYPES, title: "Guest type",
      message: `Choose ${GUEST_TYPES.join(" or ")}.`,
    }],
  };
  const help = {
    sheet: "How to fill",
    columns: [{ width: 22 }, { width: 80 }],
    data: [
      [{ value: "Column", fontWeight: "bold" }, { value: "What to enter", fontWeight: "bold" }],
      ...[
        ["Full name", "As the bartender should see it."],
        ["Staff ID", "Unique within the event. Leading zeros are kept."],
        ["Department", "Shown on the guest card."],
        ["Guest type", "Pick Staff or Manager from the dropdown."],
        ["Drink allowance", `Fills itself: ${defaultVouchers} for Staff, ${UNCAPPED} for Manager. ` +
          "Type a different number to change one staff guest's allowance."],
        ["", "Only the Guests sheet is imported. Leave unused rows empty."],
      ].filter(([column]) => !column || columns.includes(column)),
    ],
  };
  return [guests, help];
}
