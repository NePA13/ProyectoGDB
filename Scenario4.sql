-- ============================================================
-- Project:     Multicloud Database Operations
-- Scenario:    Scenario 4 - Reporting & Data Exchange
-- Authors:     Nestor Perez, Emilio Guzman, Bryan Meza
-- Date:        2026-05-09
-- Description: Crea una Vista Materializada en AWS para agregar
--              datos de reportes de HR, otorga los privilegios
--              requeridos, programa un refresco nocturno mediante
--              DBMS_SCHEDULER, exporta la MV como JSON, la importa
--              en OCI mediante el asistente de Carga de Datos,
--              analiza el JSON en una tabla relacional y ejecuta
--              consultas de gestión y un reporte JSON usando JSON_OBJECT.
-- Environment: AWS Production  | OCI Reporting 
-- ============================================================


-- ============================================================
-- PARTE 1 — AWS PRODUCTION
-- ============================================================

-- ============================================================
-- PASO 1: Otorgar privilegio faltante 
-- ============================================================

-- Otorgar el privilegio: Create any materialized view a hr
GRANT CREATE ANY MATERIALIZED VIEW TO hr;

-- ============================================================
-- PASO 2: Crear la Vista Materializada 
-- ============================================================

-- Crear una MV que agrega datos de reportes (segundo intento — éxito)

CREATE MATERIALIZED VIEW hr.mv_hr_reporting
BUILD IMMEDIATE
REFRESH COMPLETE ON DEMAND
AS
SELECT d.department_name,
       COUNT(e.employee_id)     AS headcount,
       ROUND(AVG(e.salary), 2)  AS avg_salary,
       SUM(e.salary)            AS total_payroll
FROM employees e
JOIN departments d ON e.department_id = d.department_id
GROUP BY d.department_name;


-- ============================================================
-- PASO 3: Programar refresco nocturno de MV vía DBMS_SCHEDULER
-- ============================================================

-- Resolución: otorgar CREATE JOB a HR (ver abajo)
GRANT CREATE JOB TO hr;


-- Crear el trabajo programado para el refresco automático nocturno a las 23:00
BEGIN
    DBMS_SCHEDULER.CREATE_JOB (
        job_name        => 'hr.refresh_hr_reporting_mv',
        job_type        => 'PLSQL_BLOCK',
        job_action      => 'BEGIN DBMS_MVIEW.REFRESH(''hr.mv_hr_reporting'', ''C''); END;',
        start_date      => SYSTIMESTAMP,
        repeat_interval => 'FREQ=DAILY; BYHOUR=23; BYMINUTE=0; BYSECOND=0',
        enabled         => TRUE,
        comments        => 'Refresco completo nocturno de la MV de reportes de HR'
    );
END;
/


-- ============================================================
-- PASO 4: Exportar contenidos de la MV como JSON (vía OCI Data Load / SQL Developer)
-- ============================================================
-- Una vez creada y refrescada la MV, exporte su contenido como JSON:
--   En SQL Developer: clic derecho en el resultado de la consulta > Exportar > JSON
--   Guardar archivo como: mv_hr_reporting.json
--
-- El archivo exportado (mv_hr_reporting.json) es la instantánea diaria
-- que se transferirá a OCI para los reportes.


-- ============================================================
-- PARTE 2 — OCI REPORTING DATABASE
-- ============================================================


-- ============================================================
-- PASO 5: Importar archivo JSON en OCI vía asistente de Carga de Datos
-- ============================================================
-- El archivo JSON exportado de AWS (mv_hr_reporting.json) fue importado
-- usando el asistente de Oracle Database Actions > Carga de Datos:
--   1. Navegar a Oracle Database Actions > Carga de Datos
--   2. Clic en "+ Agregar archivo" y seleccionar mv_hr_reporting.json
--   3. El estado muestra "PENDIENTE" — archivo listo, destino: ADMIN.MV_HR_REPORTING
--   4. Clic en "Cargar" — el estado cambia a "CARGADO" (verificación verde)
--   5. Nueva tabla ADMIN.MV_HR_REPORTING creada automáticamente con 1 fila
--
-- Verificar los datos importados (JSON almacenado como una sola fila en la columna RESULTS):
SELECT * FROM HR.MV_HR_REPORTING;


-- ============================================================
-- PASO 6: Analizar JSON en una tabla relacional usando JSON_TABLE
-- ============================================================

-- Extraer datos JSON en una tabla relacional REPORTING_DATA
CREATE TABLE REPORTING_DATA AS
SELECT
    jt.department_name,
    jt.headcount,
    jt.avg_salary,
    jt.total_payroll
FROM HR.MV_HR_REPORTING rd,
JSON_TABLE(
    rd.RESULTS,
    '$[0].items[*]'
    COLUMNS (
        department_name VARCHAR2(100) PATH '$.department_name',
        headcount       NUMBER        PATH '$.headcount',
        avg_salary      NUMBER        PATH '$.avg_salary',
        total_payroll   NUMBER        PATH '$.total_payroll'
    )
) jt;


-- ============================================================
-- PASO 7: Consulta de gestión — headcount y nómina por departamento
-- ============================================================

SELECT department_name, headcount, total_payroll
FROM REPORTING_DATA
ORDER BY total_payroll DESC;


-- ============================================================
-- PASO 8: Reporte JSON usando JSON_OBJECT — salida para tableros (dashboards)
-- ============================================================

SELECT JSON_OBJECT(
    'department'  VALUE department_name,
    'metrics'     VALUE JSON_OBJECT(
        'headcount'      VALUE headcount,
        'average_salary' VALUE avg_salary,
        'total_payroll'  VALUE total_payroll
    )
) AS json_report
FROM REPORTING_DATA
ORDER BY total_payroll DESC;

-- Ejemplo de salida:
-- {"department":"Sales","metrics":{"headcount":34,"average_salary":8955.88,"total_payroll":304500}}