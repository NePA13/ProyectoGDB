-- ============================================================
-- Project:     Multicloud Database Operations
-- Scenario:    Scenario 5 - Backup & Recovery
-- Authors:     Nestor Perez, Emilio Guzman, Bryan Meza
-- Date:        2026-05-09
-- Description: Verifica el modo ARCHIVELOG, implementa una estrategia
--              de respaldo RMAN nivel 0 y nivel 1 con política de
--              retención, programa un respaldo lógico expdp nocturno,
--              realiza una recuperación Flashback por error humano
--              (Sub-escenario A), y ejecuta el Data Recovery Advisor
--              de RMAN para falla física (Sub-escenario B). La
--              verificación final confirma que la PDB abre con éxito.
-- Environment: AWS Production
-- ============================================================


-- ============================================================
-- PARTE 1 — VERIFICACIÓN DEL MODO ARCHIVELOG
-- Comandos ejecutados en SQL*Plus como SYSDBA
-- ============================================================

-- Conectarse a SQL*Plus como SYSDBA:
--   Enter user-name: / as sysdba
--   Connected to: Oracle Database 19c Enterprise Edition

-- Verificar que la base de datos está funcionando en modo ARCHIVELOG
SELECT log_mode FROM v$database;

-- En caso de que el resultado sea NOARCHIVELOG, ejecutar los siguientes comandos para habilitarlo:

-- SHUTDOWN IMMEDIATE;
-- STARTUP MOUNT;
-- ALTER DATABASE ARCHIVELOG;
-- ALTER DATABASE OPEN;
-- ============================================================
-- PARTE 2 — ESTRATEGIA DE RESPALDO RMAN
-- Todos los comandos ejecutados dentro de RMAN (rman target /)
-- ============================================================

-- PASO 1: Configurar política de retención (ventana de recuperación de 7 días)
-- RMAN> CONFIGURE RETENTION POLICY TO RECOVERY WINDOW OF 7 DAYS;

-- PASO 2: Respaldo completo Nivel 0 (semanal) — incluye logs archivados
-- RMAN> BACKUP INCREMENTAL LEVEL 0 DATABASE PLUS ARCHIVELOG;

-- PASO 3: Respaldo incremental Nivel 1 (diario)
-- RMAN> BACKUP INCREMENTAL LEVEL 1 DATABASE PLUS ARCHIVELOG;


-- ============================================================
-- PARTE 3 — RESPALDO LÓGICO EXPDP (programado vía DBMS_SCHEDULER)
-- Comandos ejecutados en SQL Developer como SYSDBA
-- ============================================================

-- Creación del objeto directorio para el archivo dump
CREATE OR REPLACE DIRECTORY dpump_dir AS 'E:\database\admin\dpump';

-- Otorgar acceso de lectura/escritura en el directorio a HR
GRANT READ, WRITE ON DIRECTORY dpump_dir TO hr;

-- Creación de trabajo programado: exportación Data Pump nocturna a las 23:30
BEGIN
    DBMS_SCHEDULER.CREATE_JOB (
        job_name        => 'NIGHTLY_HR_EXPORT',
        job_type        => 'PLSQL_BLOCK',
        job_action      => '
            DECLARE
                h1 NUMBER;
            BEGIN
                h1 := DBMS_DATAPUMP.OPEN(''EXPORT'',''SCHEMA'',NULL,''HR_EXPORT_JOB'',''LATEST'');
                DBMS_DATAPUMP.ADD_FILE(h1,''hr_backup.dmp'',''DPUMP_DIR'',REUSEFILE=>1);
                DBMS_DATAPUMP.METADATA_FILTER(h1,''SCHEMA_EXPR'',''IN (''''HR'''')'');
                DBMS_DATAPUMP.START_JOB(h1);
                DBMS_DATAPUMP.DETACH(h1);
            END;',
        start_date      => SYSTIMESTAMP,
        repeat_interval => 'FREQ=DAILY; BYHOUR=23; BYMINUTE=30',
        enabled         => TRUE,
        comments        => 'Respaldo lógico nocturno del esquema HR'
    );
END;
/


-- ============================================================
-- PARTE 4 — SUB-ESCENARIO A: Recuperación Flashback (Error Humano)
-- ============================================================

-- PASO A1: Simular el error — UPDATE masivo sin cláusula WHERE
-- 1. Simulación de error para el sub-escenario de recuperación A
UPDATE hr.employees SET salary = 5000;
COMMIT;
-- Resultado: 107 filas actualizadas. Commit completado.
-- Todos los valores de salario sobrescritos con 5000.


-- PASO A2: Flashback Query — paso de diagnóstico para verificar datos de undo
-- Usando consulta flashback para deshacer los cambios
SELECT employee_id, salary
FROM hr.employees
AS OF TIMESTAMP (SYSTIMESTAMP - INTERVAL '5' MINUTE);


-- PASO A3: Primer intento de flashback — falla debido a conflicto con MV
-- Habilitando el movimiento de filas (es un requisito para flashback table)
ALTER TABLE hr.employees ENABLE ROW MOVEMENT;

-- Restaurando la tabla
FLASHBACK TABLE hr.employees TO TIMESTAMP (SYSTIMESTAMP - INTERVAL '5' MINUTE);

-- PASO A4: Eliminar la MV que bloquea y reintentar con una ventana de tiempo mayor
ALTER TABLE hr.employees ENABLE ROW MOVEMENT;

DROP MATERIALIZED VIEW hr.mv_hr_reporting;

FLASHBACK TABLE hr.employees TO TIMESTAMP (SYSTIMESTAMP - INTERVAL '25' MINUTE);

-- Restaurando la tabla

-- PASO A5: Verificar que los valores de salario fueron restaurados correctamente
SELECT employee_id, salary
FROM hr.employees;

-- PASO A6: Recrear la MV eliminada en el Paso A4
CREATE MATERIALIZED VIEW hr.mv_hr_reporting
BUILD IMMEDIATE
REFRESH COMPLETE ON DEMAND
AS
SELECT d.department_name,
       COUNT(e.employee_id)    AS headcount,
       ROUND(AVG(e.salary), 2) AS avg_salary,
       SUM(e.salary)           AS total_payroll
FROM employees e
JOIN departments d ON e.department_id = d.department_id
GROUP BY d.department_name;
-- Resultado: Vista materializada HR.MV_HR_REPORTING creada.


-- ============================================================
-- PARTE 5 — SUB-ESCENARIO B: RMAN Data Recovery Advisor (Falla Física)
-- Todos los comandos ejecutados en la consola de RMAN y SQL*Plus
-- ============================================================

-- PASO B1: Simular falla física — renombrar SYSAUX01.DBF a nivel de SO
-- Realizado a través del Explorador de Windows en el servidor:
--   Archivo SYSAUX01.DBF renombrado a SYSAUX01.DBF.bak
--   Advertencia de Windows: "Si cambia la extensión de un archivo,
--   el archivo podría quedar inutilizable." — confirmado Sí


-- PASO B2: Confirmar que la PDB falla al abrir (SQL*Plus como SYSDBA)
-- SQL> ALTER SESSION SET CONTAINER = orcl;   --> Sesión alterada.
-- SQL> SHUTDOWN IMMEDIATE;                   --> Base de datos Pluggable cerrada.
-- SQL> SHOW CON_NAME;                        --> CON_NAME = ORCL
-- SQL> STARTUP;
-- Resultado (errores):
--   ORA-65368: no se puede abrir la base de datos pluggable debido a errores durante la recuperación
--   ORA-01110: archivo de datos 10: 'F:\ORADATA\ORCLCDB\ORCL\SYSAUX01.DBF'


-- PASO B3: RMAN — LIST FAILURE y ADVISE FAILURE
-- Conectarse a RMAN en el CDB root: rman target /
--
-- RMAN> LIST FAILURE;

-- RMAN> ADVISE FAILURE;

-- PASO B4: RMAN — REPAIR FAILURE PREVIEW (revisión obligatoria antes de reparar)
-- RMAN> REPAIR FAILURE PREVIEW;

-- PASO B5: RMAN — REPAIR FAILURE NOPROMPT (ejecutar la reparación)
-- RMAN> REPAIR FAILURE NOPROMPT;

-- PASO B6: Verificar que la PDB abre y el esquema HR es accesible (SQL*Plus)
-- SQL> STARTUP;

-- Verificar que el esquema HR es totalmente accesible tras la recuperación:
SELECT employee_id, salary
FROM hr.employees;
-- Resultado: 50 filas obtenidas — esquema HR totalmente accesible.