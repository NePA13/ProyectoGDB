-- ============================================================
-- Project:     Multicloud Database Operations
-- Scenario:    Scenario 3 - Concurrency Incident
-- Authors:     Nestor Perez, Emilio Guzman, Bryan Meza
-- Date:        2026-05-09
-- Description: Simula un conflicto de bloqueo ejecutando un UPDATE
--              sin COMMIT en la Sesión A (SQL*Plus como SYSDBA)
--              y un UPDATE concurrente en la Sesión B (SQL Developer
--              como HR). Diagnostica la cadena de bloqueo usando
--              v$session y v$lock, resuelve el conflicto con
--              ALTER SYSTEM KILL SESSION, y verifica que el
--              bloqueo se libere. Incluye medidas preventivas.
-- Environment: AWS Production | PDB ORCL
-- ============================================================


-- ============================================================
-- PREPARACIÓN — Abrir tres conexiones simultáneas
-- ============================================================
-- Conexión 1 (Sesión A):   SQL*Plus como SYS  → simula el bloqueo
-- Conexión 2 (Sesión B):   SQL Developer como HR  → queda bloqueada
-- Conexión 3 (Sesión DBA): SQL Developer como SYS → diagnostica y resuelve
--
-- En Sesión A (SQL*Plus), cambiar al PDB antes de cualquier cosa:
--   Enter user-name: / as sysdba
--   SQL> ALTER SESSION SET CONTAINER = ORCL;
--   SQL> SHOW CON_NAME;   --> debe mostrar: ORCL
-- ============================================================


-- ============================================================
-- PASO 1: SESIÓN A — SQL*Plus (SYS en PDB ORCL)
-- Crear el bloqueo — NO hacer COMMIT
-- ============================================================

-- Escenario 3: Incidente de Concurrencia
-- Sesión A: actualizar una fila y mantener el bloqueo SIN hacer COMMIT
UPDATE hr.employees
SET    salary = salary + 100
WHERE  employee_id = 107;

-- *** NO HACER COMMIT — dejar esta sesión abierta ***
-- Esto simula a un usuario que inició una transacción y nunca la liberó
-- (cliente caído, COMMIT olvidado, error de aplicación).
-- Cambiar a la Sesión B (SQL Developer como HR) y ejecutar el PASO 2.


-- ============================================================
-- PASO 2: SESIÓN B — SQL Developer (HR en PDB ORCL)
-- UPDATE concurrente sobre la misma fila — quedará bloqueada
-- ============================================================

-- Escenario 3: Incidente de Concurrencia
-- Sesión B: intenta actualizar el mismo empleado — se congelará
UPDATE hr.employees
SET    salary = salary + 100
WHERE  employee_id = 107;

-- *** Esta instrucción parecerá congelada — eso es lo esperado ***
-- La Sesión B está esperando que la Sesión A libere el bloqueo.
-- Cambiar a la Sesión DBA (SQL Developer como SYS) y ejecutar el PASO 3.


-- ============================================================
-- PASO 3: SESIÓN DBA — SQL Developer (SYS en PDB ORCL)
-- Identificar la sesión bloqueadora con v$session
-- ============================================================

-- Vista rápida: qué sesión está bloqueada y quién la está bloqueando
SELECT
    blocking_session AS "Blocking SID",
    sid              AS "Waiting SID",
    serial#          AS "Waiting Serial#",
    wait_class,
    seconds_in_wait
FROM v$session
WHERE blocking_session IS NOT NULL;

-- Anotar los valores obtenidos:
--   Blocking SID   → SID de la sesión que tiene el lock (Sesión A)
--   Waiting SID    → SID de la sesión en espera (Sesión B)
--   Waiting Serial#→ Serial# de la sesión en espera


-- ============================================================
-- PASO 4: SESIÓN DBA — Obtener el Serial# del bloqueante
-- Necesario para ejecutar el KILL en el Paso 5
-- ============================================================

-- Reemplazar &BLOCKING_SID con el valor obtenido en el Paso 3
SELECT sid, serial#, username, machine, status
FROM   v$session
WHERE  sid = &BLOCKING_SID;

-- Anotar el serial# de esta fila — es el del BLOQUEANTE (Sesión A)


-- ============================================================
-- PASO 5: SESIÓN DBA — Cadena completa con objeto bloqueado
-- ============================================================

-- Obtener información detallada del bloqueo: usuarios, máquinas y objeto
SELECT
    s1.username || '@' || s1.machine AS "BLOCKING_USER",
    s1.sid                           AS "BLOCKING_SID",
    s1.serial#                       AS "BLOCKING_SERIAL",
    s2.username || '@' || s2.machine AS "WAITING_USER",
    s2.sid                           AS "WAITING_SID",
    s2.serial#                       AS "WAITING_SERIAL",
    o.object_name                    AS "LOCKED_OBJECT"
FROM v$lock     l1
JOIN v$session  s1 ON s1.sid  = l1.sid
JOIN v$lock     l2 ON l1.id1  = l2.id1 AND l1.id2 = l2.id2
JOIN v$session  s2 ON s2.sid  = l2.sid
JOIN dba_objects o ON l1.id1  = o.object_id
WHERE l1.block = 1 AND l2.request > 0;

-- Nota: si esta query devuelve 0 filas, Oracle no expuso el par
-- completo en v$lock en ese momento. Los Pasos 3 y 4 son
-- suficientes para documentar la cadena de bloqueo completa.


-- ============================================================
-- PASO 6: SESIÓN DBA — Resolver el conflicto
-- Matar la sesión bloqueante con el SID y SERIAL# del Paso 4
-- ============================================================

-- Reemplazar con los valores reales obtenidos en los pasos anteriores
-- Formato obligatorio: 'SID,SERIAL#' separados por coma
ALTER SYSTEM KILL SESSION '&BLOCKING_SID,&BLOCKING_SERIAL' IMMEDIATE;

-- Después de la ejecución:
--   - La Sesión A queda terminada y su transacción hace ROLLBACK automático
--   - La Sesión B se desbloquea y su UPDATE completa automáticamente
-- Nota: el formato 'SERIAL#' solo (sin SID) devuelve ORA-00026.
--       Siempre usar el formato completo 'SID,SERIAL#'.


-- ============================================================
-- PASO 7: SESIÓN B — Confirmar y hacer COMMIT
-- ============================================================

-- La Sesión B recibió el resultado de su UPDATE al liberarse el lock.
-- Confirmar la transacción:
COMMIT;

-- Verificar que el salario se actualizó correctamente:
SELECT employee_id, salary
FROM   hr.employees
WHERE  employee_id = 107;


-- ============================================================
-- PASO 8: SESIÓN DBA — Verificar que no hay bloqueos activos
-- ============================================================

-- Re-ejecutar la query de sesión bloqueadora — debe devolver 0 filas
SELECT
    blocking_session AS "Blocking SID",
    sid              AS "Waiting SID",
    serial#          AS "Waiting Serial#",
    wait_class,
    seconds_in_wait
FROM v$session
WHERE blocking_session IS NOT NULL;

-- Resultado esperado: 0 rows fetched — confirma que el bloqueo fue liberado


-- ============================================================
-- MEDIDAS PREVENTIVAS
-- ============================================================

-- Medida 1: Timeout de lock a nivel de sesión
-- Evita que una sesión espere indefinidamente por un lock.
-- Después de N segundos Oracle lanza ORA-00054 en lugar de colgar.
ALTER SESSION SET DDL_LOCK_TIMEOUT = 30;

-- Medida 2: SELECT FOR UPDATE NOWAIT
-- Las aplicaciones deben detectar contención antes de modificar un row.
-- Si el row está bloqueado Oracle retorna ORA-00054 de inmediato.
SELECT employee_id, salary
FROM   hr.employees
WHERE  employee_id = 107
FOR UPDATE NOWAIT;

-- Medida 3: Disciplina de COMMIT en la aplicación
-- Las transacciones deben ser cortas y cerrar con COMMIT explícito
-- inmediatamente después del DML. Nunca dejar una sesión con una
-- transacción abierta sin supervisión — es la causa más común de bloqueos.


-- ============================================================
-- FIN DEL SCRIPT - Scenario 3
-- ============================================================
