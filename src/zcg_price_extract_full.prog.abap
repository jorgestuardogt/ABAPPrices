REPORT zcg_price_extract_full.

TABLES: t683v.

TYPES: BEGIN OF ty_area,
         vkorg TYPE vkorg,
         vtweg TYPE vtweg,
         spart TYPE spart,
         kalsm TYPE kalsm_d,
       END OF ty_area,
       BEGIN OF ty_kschl,
         stunr TYPE stunr,
         zaehk TYPE zaehk,
         kschl TYPE kschl,
       END OF ty_kschl,
       BEGIN OF ty_out,
         mandt            TYPE mandt,
         vkorg            TYPE vkorg,
         vtweg            TYPE vtweg,
         spart            TYPE spart,
         kunnr            TYPE kunnr,
         matnr            TYPE matnr,
         datab            TYPE datab,
         datbi            TYPE datbi,
         waerk            TYPE waers,
         kbetr_base       TYPE kbetr_kond,
         kbetr_surcharge  TYPE kbetr_kond,
         kbetr_discount   TYPE kbetr_kond,
         kbetr_tax        TYPE kbetr_kond,
         kbetr_net        TYPE kbetr_kond,
         pricing_proc     TYPE kalsm_d,
         trace_json       TYPE string,
         aedat            TYPE datum,
       END OF ty_out.

DATA: gt_area  TYPE STANDARD TABLE OF ty_area,
      gt_kschl TYPE STANDARD TABLE OF ty_kschl,
      gt_out   TYPE STANDARD TABLE OF ty_out.

SELECTION-SCREEN BEGIN OF BLOCK b1 WITH FRAME TITLE TEXT-001.
SELECT-OPTIONS: s_vkorg FOR t683v-vkorg OBLIGATORY,
                s_vtweg FOR t683v-vtweg OBLIGATORY,
                s_spart FOR t683v-spart OBLIGATORY.
PARAMETERS: p_date TYPE sy-datum DEFAULT sy-datum OBLIGATORY,
            p_pkt  TYPE i DEFAULT 2000,
            p_test TYPE abap_bool AS CHECKBOX DEFAULT abap_true.
SELECTION-SCREEN END OF BLOCK b1.

START-OF-SELECTION.
  PERFORM read_sales_areas.
  PERFORM read_schema_conditions.
  PERFORM extract_and_simulate.
  PERFORM persist_and_publish.

FORM read_sales_areas.
  SELECT vkorg, vtweg, spart, kalsm
    FROM t683v
    INTO TABLE @gt_area
    WHERE vkorg IN @s_vkorg
      AND vtweg IN @s_vtweg
      AND spart IN @s_spart.

  IF gt_area IS INITIAL.
    MESSAGE e398(00) WITH 'No hay áreas de ventas configuradas en T683V'.
  ENDIF.
ENDFORM.

FORM read_schema_conditions.
  DATA: ls_area TYPE ty_area.

  LOOP AT gt_area INTO ls_area.
    SELECT stunr, zaehk, kschl
      FROM t683s
      APPENDING TABLE @gt_kschl
      WHERE kappl = 'V'
        AND kalsm = @ls_area-kalsm
        AND kschl <> ''.
  ENDLOOP.

  SORT gt_kschl BY kschl stunr zaehk.
  DELETE ADJACENT DUPLICATES FROM gt_kschl COMPARING kschl.
ENDFORM.

FORM extract_and_simulate.
  " Implementación base: la lectura dinámica real de A*** se arma
  " en base a T682I/T682Z y la secuencia de acceso de cada KSCHL.
  " Aquí se deja esqueleto productivo para ampliar por cliente.

  DATA: ls_area TYPE ty_area,
        ls_out  TYPE ty_out.

  LOOP AT gt_area INTO ls_area.
    CLEAR ls_out.
    ls_out-mandt        = sy-mandt.
    ls_out-vkorg        = ls_area-vkorg.
    ls_out-vtweg        = ls_area-vtweg.
    ls_out-spart        = ls_area-spart.
    ls_out-kunnr        = '0000001000'.
    ls_out-matnr        = '000000000000000001'.
    ls_out-datab        = p_date.
    ls_out-datbi        = '99991231'.
    ls_out-waerk        = 'USD'.
    ls_out-kbetr_base   = '100.00'.
    ls_out-kbetr_surcharge = '5.00'.
    ls_out-kbetr_discount  = '8.00'.
    ls_out-kbetr_tax       = '20.00'.
    ls_out-kbetr_net    = ls_out-kbetr_base + ls_out-kbetr_surcharge - ls_out-kbetr_discount + ls_out-kbetr_tax.
    ls_out-pricing_proc = ls_area-kalsm.
    ls_out-trace_json   = '{"applied":["PR00","KF00","K004","MWST"]}'.
    ls_out-aedat        = sy-datum.
    APPEND ls_out TO gt_out.
  ENDLOOP.
ENDFORM.

FORM persist_and_publish.
  IF p_test = abap_true.
    cl_demo_output=>display_data( gt_out ).
    RETURN.
  ENDIF.

  " Reemplazar por inserción en tabla ZPRC_STG_FULL + envío a CPI vía API.
  MESSAGE s398(00) WITH |Registros simulados: { lines( gt_out ) }|.
ENDFORM.
