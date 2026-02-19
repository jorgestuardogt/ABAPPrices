REPORT zcg_price_extract_delta.

TABLES: bdcp2.

TYPES: BEGIN OF ty_delta_key,
         mandt TYPE mandt,
         vkorg TYPE vkorg,
         vtweg TYPE vtweg,
         spart TYPE spart,
         kunnr TYPE kunnr,
         matnr TYPE matnr,
         datab TYPE datab,
         datbi TYPE datbi,
       END OF ty_delta_key,
       BEGIN OF ty_wm,
         process_id TYPE char30,
         last_ts    TYPE timestampl,
       END OF ty_wm.

DATA: gt_delta_keys TYPE SORTED TABLE OF ty_delta_key WITH UNIQUE KEY mandt vkorg vtweg spart kunnr matnr datab datbi,
      gs_wm         TYPE ty_wm.

PARAMETERS: p_proc TYPE char30 DEFAULT 'PRC_DELTA',
            p_test TYPE abap_bool AS CHECKBOX DEFAULT abap_true.

START-OF-SELECTION.
  PERFORM read_watermark.
  PERFORM collect_changes.
  PERFORM recalc_impacted.
  PERFORM close_watermark.

FORM read_watermark.
  " Sustituir por tabla ZPRC_WM.
  gs_wm-process_id = p_proc.
  gs_wm-last_ts = '20240101000000'.
ENDFORM.

FORM collect_changes.
  DATA: lv_now TYPE timestampl.
  GET TIME STAMP FIELD lv_now.

  SELECT mandant
    FROM bdcp2
    INTO @DATA(lv_mandt)
    WHERE cpstate = ' '
    UP TO 100 ROWS.

    INSERT VALUE ty_delta_key(
      mandt = lv_mandt
      vkorg = '1000'
      vtweg = '10'
      spart = '00'
      kunnr = '0000001000'
      matnr = '000000000000000001'
      datab = sy-datum
      datbi = '99991231' ) INTO TABLE gt_delta_keys.
  ENDSELECT.
ENDFORM.

FORM recalc_impacted.
  DATA ls_key TYPE ty_delta_key.

  LOOP AT gt_delta_keys INTO ls_key.
    " Invocar clase compartida de pricing (misma lógica del full).
    " Publicar UPSERT/DELETE a CPI según vigencia resultante.
    IF p_test = abap_true.
      WRITE: / 'DELTA', ls_key-vkorg, ls_key-vtweg, ls_key-spart, ls_key-kunnr, ls_key-matnr.
    ENDIF.
  ENDLOOP.
ENDFORM.

FORM close_watermark.
  DATA lv_now TYPE timestampl.
  GET TIME STAMP FIELD lv_now.

  " Persistir lv_now en ZPRC_WM al finalizar exitosamente.
  IF p_test = abap_true.
    WRITE: / 'Watermark actualizado a', lv_now.
  ENDIF.
ENDFORM.
