namespace('kivi.InventoryMobile', function(ns) {

  ns.check_part = () => {
    const partnumber = $('#partnumber').val();
    const data       = [];

    data.push({ name: 'action',     value: 'Inventory/transfer_check_part_mobile' });
    data.push({ name: 'partnumber', value: partnumber });
    $.get("controller.pl", data, kivi.eval_json_result);
  };

  ns.popupError = (params) => {
    $('#error_title').text(params.title);
    $('#error_text').text(params.text);
    $('#error_input').text(params.input);

    $('#error_popup').modal('open');
  }

  ns.addQty = (ident, qty, max) => {
    let cur_qty = $('#qty_' + ident).val();
    cur_qty = kivi.parse_amount(cur_qty);

    if (cur_qty === undefined)
      cur_qty = 0;

    cur_qty += qty;

    if (cur_qty < 0)
      cur_qty = 0;
    if (cur_qty > max)
      cur_qty = max;

    $('#qty_' + ident).val(kivi.format_amount(cur_qty, -2));
  };

  ns.do_transfer = () => {
    const data = [];
    data.push({ name: 'action',            value: 'Inventory/transfer_do_transfer_mobile' });
    data.push({ name: 'session_value_key', value: $('#session_value_key').val() });
    $.get("controller.pl", data, kivi.eval_json_result);
  };

  ns.html5Qrcode = undefined;

  ns.onScanSuccess = async (decodedText, decodedResult) => {
    ns.stopCamera();

    $('#partnumber').val(decodedText).change();
    ns.check_part();
  };

  ns.onStartCamaraFailure = (err) => {
    ns.popupError({title: kivi.t8("Starting camera failed"), text: "", input: err});
  };

  ns.toggleCamera = () => {
    if (ns.html5Qrcode === undefined || ns.html5Qrcode.getState() == Html5QrcodeScannerState.NOT_STARTED) {
      ns.startCamera();
    } else {
      ns.stopCamera();
    }
  };

  ns.startCamera = () => {
    ns.html5Qrcode = new Html5Qrcode("EANreader",
                                     { formatsToSupport: [ Html5QrcodeSupportedFormats.EAN_13 ] });
    ns.html5Qrcode.start({ facingMode: "environment" },
                         { fps: 10,
                           qrbox: { width: 190, height: 140}
                         },
                         ns.onScanSuccess,
                         (error) => {} // parse error - ignore
                        )
      .catch(ns.onStartCamaraFailure);
  };

  ns.stopCamera = async () => {
    await ns.html5Qrcode.stop();
    ns.html5Qrcode.clear();
  };

});
