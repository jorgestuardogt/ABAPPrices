# Diseño de sincronización de precios y descuentos SAP ECC → Salesforce Consumer Goods

## 1) Objetivo
Construir un modelo **precalculado por cliente-material-fecha** para exportarlo desde dos mandantes SAP ECC hacia Salesforce Consumer Goods mediante MuleSoft, minimizando explosión combinatoria y garantizando trazabilidad de condiciones SD (precios, cargos, descuentos, impuestos).

## 2) Principios de diseño
1. **Filtro funcional temprano por área de ventas** (`VKORG/VTWEG/SPART`) usando `T683V` para determinar el procedimiento de cálculo (`KALSM`) y las clases de condición relevantes.
2. **No leer universos completos** de `KNA1/MARA`: derivar clientes/materiales a partir de las secuencias de acceso parametrizadas y vigencias (`DATAB/DATBI`).
3. **Dos salidas complementarias**:
   - **Snapshot masivo** (rebuild controlado).
   - **Delta incremental** con punteros de modificación + cambios de condiciones.
4. **Modelo canónico plano** para Salesforce: una lista final por cliente/material con importes netos y desagregados.
5. **Desacople con eventos**: ECC publica en CPI, CPI normaliza y enruta a Solace, MuleSoft consume y carga Salesforce.

## 3) Arquitectura objetivo (2 ECC, CPI Azure, Solace AWS, MuleSoft AWS)

### Flujo masivo
ECC (mandante A/B) → IDoc/JSON (OData o RFC) → CPI (normalización y partición) → Solace topic/queue → MuleSoft batch API → Salesforce CG Cloud.

### Flujo delta
ECC Change Pointers + tablas de condición modificadas → programa delta ABAP → CPI (enriquecimiento y deduplicación) → Solace → MuleSoft upsert parcial Salesforce.

### Topología recomendada
- **Topic Solace**: `sap/pricing/{client}/{mode}` donde `mode=full|delta`.
- **Consumer groups MuleSoft** por país/canal para escalar horizontalmente.
- **Clave idempotente**: `MANDT|VKORG|VTWEG|SPART|KUNNR|MATNR|VALID_FROM|VALID_TO`.

## 4) Modelo de datos simplificado para Salesforce

Entidad de integración `PriceConditionResolved`:
- `salesOrg`, `distChannel`, `division`
- `customerExternalId`, `materialExternalId`
- `validFrom`, `validTo`, `currency`, `uom`
- `basePrice`
- `surchargesTotal`
- `discountsTotal`
- `taxesTotal`
- `netPrice`
- `pricingProcedure`, `conditionTrace` (JSON breve con KSCHL/KNUMH aplicadas)
- `sourceClient`, `sourceSystem`, `lastChangeTs`

## 5) Lógica de determinación (dinámica y parametrizada)

### 5.1 Determinar procedimiento por área de ventas
1. Leer `T683V` por `VKORG/VTWEG/SPART`.
2. Obtener `KALSM`.
3. Leer pasos del esquema en `T683S` y extraer `KSCHL` activas.

### 5.2 Resolver accesos por condición (sin hardcode rígido)
1. Para cada `KSCHL`, obtener secuencia de acceso (`T685A-KVEWE/KOTABNR`).
2. Leer `T682I/T682Z` para identificar tablas A*** y campos llave.
3. Construir `SELECT` dinámico solo para la vigencia requerida (`DATAB <= p_date <= DATBI`) y área de ventas.
4. Reducir cardinalidad generando solo combinaciones realmente existentes en registros de condición.

### 5.3 Simulación y agregación de componentes
- Clasificar `KSCHL` por tipo funcional:
  - **Precio base**: p.ej. `PR00`, `ZPR0`
  - **Cargos**: p.ej. `KF00`, `ZFR1`
  - **Descuentos**: p.ej. `K004`, `K005`, `ZDI1`
  - **Impuestos**: p.ej. `MWST`, `J*`
- Resolver importes desde `KONH/KONP` + moneda/unidad.
- Aplicar exclusiones/prioridades según pasos `T683S-STUNR/ZAEHK`.
- Salida final con neto calculado:

`netPrice = basePrice + surchargesTotal - discountsTotal + taxesTotal`

## 6) Programa ABAP 1: Carga masiva
Nombre sugerido: `ZCG_PRICE_EXTRACT_FULL`

### Parámetros
- `S_VKORG`, `S_VTWEG`, `S_SPART`
- `P_DATE` (fecha de simulación)
- `P_PKT` tamaño de paquete
- `P_DEST` destino lógico (CPI)

### Etapas
1. Validar área de ventas y obtener `KALSM` desde `T683V`.
2. Construir catálogo de condiciones por `T683S`.
3. Resolver selectores dinámicos por secuencias de acceso.
4. Simular precios por lote cliente/material.
5. Persistir staging (`ZPRC_STG_FULL`) + publicar payload a CPI.
6. Registrar corrida y métricas (`ZPRC_RUN_LOG`).

### Recomendaciones de performance
- Procesamiento por paquetes (`OPEN CURSOR` / `FETCH NEXT CURSOR`).
- Uso de tablas hash internas para lookup de `KONP`.
- Índices en staging por `VKORG VTWEG SPART KUNNR MATNR DATAB DATBI`.
- Paralelización por particiones de cliente o material (jobs en SM36).

## 7) Programa ABAP 2: Delta incremental con punteros
Nombre sugerido: `ZCG_PRICE_EXTRACT_DELTA`

### Fuentes delta
1. **Change pointers** (`BDCP2`) para mensajes propios de maestro relevante (cliente/material clasificaciones y datos de ventas).
2. Cambios en condiciones SD (`CDHDR/CDPOS` para objetos de condición, más control por `KONH-AEDAT`).
3. Opcional: watermark técnico por timestamp en `ZPRC_WM`.

### Lógica
1. Leer watermark anterior.
2. Extraer claves impactadas (cliente/material/área de ventas).
3. Recalcular únicamente combinaciones impactadas con la misma lógica del masivo.
4. Publicar eventos `UPSERT` y `DELETE` (si condición dejó de estar vigente).
5. Actualizar watermark al cierre transaccional exitoso.

## 8) Diseño de integración CPI + Solace + MuleSoft

### CPI
- iFlow de entrada por sistema fuente (ECC A/B).
- Validación esquema JSON + enriquecimiento técnico.
- Mapeo a formato canónico común.
- Publicación a Solace con headers:
  - `eventType`, `sourceClient`, `runId`, `hashKey`, `mode`.

### Solace
- `topic` para fan-out; `queue` durable por consumidor Mule.
- Reintento y DLQ para mensajes inválidos.

### MuleSoft
- API-led: Experience API (Salesforce), Process API (pricing canonical), System API (Solace).
- Batch upsert en Salesforce con control de límites API (chunking + backoff).
- Idempotencia por `externalId`.

### Salesforce Consumer Goods restricciones
- Limitar campos y frecuencia para evitar saturación de sincronizaciones móviles/offline.
- Mantener payload plano; evitar enviar jerarquías profundas de condiciones.
- Publicar sólo vigentes + horizonte definido (ej. 90 días) para reducir volumen.

## 9) Parametrización recomendada Z*
- `ZPRC_KSCHL_MAP`: mapea `KSCHL -> {BASE|SURCHARGE|DISCOUNT|TAX}`.
- `ZPRC_AREA_SCOPE`: áreas de ventas habilitadas y prioridad.
- `ZPRC_INT_DEST`: destinos CPI/Solace por mandante.
- `ZPRC_DELTA_OBJ`: objetos habilitados para punteros y reglas de impacto.

## 10) Gobierno, monitoreo y auditoría
- Correlación extremo a extremo por `runId`.
- KPIs: registros procesados, rechazados, latencia, throughput.
- Bitácora funcional por clave cliente-material para soporte comercial.

## 11) Estrategia de despliegue
1. Piloto en 1 área de ventas.
2. Ajuste de clases de condición y mapeo fiscal.
3. Activar delta y comparar contra snapshot.
4. Escalar progresivamente por canal/región.

