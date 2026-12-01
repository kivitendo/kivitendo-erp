namespace('kivi.InventoryMobile', function(ns) {

  ns.check_part = () => {
    const ean = $('#ean').val();
    const data = [];

    data.push({ name: 'action', value: 'Inventory/transfer_check_part_mobile' });
    data.push({ name: 'ean',    value: ean });
    $.get("controller.pl", data, kivi.eval_json_result);
  };

  ns.popupPartNotFound = (ean) => {
    $('#vendor_name').text(vn);
    $('#vendor_not_found_error').modal('open');
  };

  ns.popupError = (params) => {
    console.log(params);
    $('#error_title').text(params.title);
    $('#error_text').text(params.text);
    $('#error_input').text(params.input);

    $('#error_popup').modal('open');
  }

  ns.addQty = (bin_id, qty, max) => {
    let cur_qty = $('#qty_' + bin_id).val();
    cur_qty = kivi.parse_amount(cur_qty);

    if (cur_qty === undefined)
      cur_qty = 0;

    cur_qty += qty;

    if (cur_qty < 0)
      cur_qty = 0;
    if (cur_qty > max)
      cur_qty = max;

    $('#qty_' + bin_id).val(kivi.format_amount(cur_qty, -2));
  };

  ns.do_transfer = () => {
    const data = [];
    data.push({ name: 'action',            value: 'Inventory/transfer_do_transfer_mobile' });
    data.push({ name: 'session_value_key', value: $('#session_value_key').val() });
    $.get("controller.pl", data, kivi.eval_json_result);
  };

  ns.html5Qrcode;

  ns.onScanSuccess = async (decodedText, decodedResult) => {
    // stop camera
    await ns.html5Qrcode.stop();

    console.log("bb: ScanSuccess:");
    console.log(decodedText);
    console.log(decodedResult);

    $('#ean').val(decodedText).change();
    ns.check_part();
  };

  ns.onScanFailure = (error) => {
    // handle scan failure, usually better to ignore and keep scanning.
    console.warn(`Code scan error = ${error}`);
  };

  ns.startCamera = () => {
    ns.html5Qrcode = new Html5Qrcode("EANreader",
                                     { formatsToSupport: [ Html5QrcodeSupportedFormats.EAN_13 ] });

    ns.html5Qrcode.start({ facingMode: "environment" },
      { fps: 10, qrbox: { width: 300, height: 200 } },
      ns.onScanSuccess, ns.onScanFailure
    );
  };

});
