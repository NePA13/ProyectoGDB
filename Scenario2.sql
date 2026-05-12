-- ============================================================
-- Project:     Multicloud Database Operations
-- Scenario:    Scenario 2 - Performance Crisis
-- Authors:     Nestor Perez, Emilio Guzman, Bryan Meza
-- Date:        2026-05-09
-- Description: Captura el plan de ejecución de una consulta pesada
--              de reportes antes de la optimización, aplica dos
--              estrategias (índices y una vista pre-unificada),
--              y luego captura el plan de ejecución después para
--              documentar la mejora medible.
-- Environment: AWS Production
-- ============================================================


-- ============================================================
-- PASO 1: Generar el plan de ejecución para la consulta pesada (ANTES)
-- ============================================================

-- Paso 1: Generar el plan de ejecución para la consulta pesada
EXPLAIN PLAN FOR
SELECT d.department_name, l.city, count(e.employee_id) as total_employees, avg(e.salary)
as avg_salary
FROM hr.employees e
JOIN hr.departments d ON e.department_id = d.department_id
JOIN hr.locations l ON d.location_id = l.location_id
JOIN hr.job_history jh ON e.employee_id = jh.employee_id
GROUP BY d.department_name, l.city
ORDER BY avg_salary DESC;


-- ============================================================
-- PASO 2: Ver el plan de ejecución (ANTES de la optimización)
-- ============================================================

-- Paso 2: Ver el plan de ejecución
-- Esperado: TABLE ACCESS FULL en EMPLOYEES, valores de Costo elevados
SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY);


-- ============================================================
-- PASO 3: Aplicar Optimización 1 — Crear índices de soporte
-- ============================================================

-- Optimización 1

-- 1. Optimización de Employees (Cubre el JOIN con la estimación del salario)
CREATE INDEX hr.idx_emp_dept_sal ON hr.employees(department_id, salary, employee_id);

-- 2. Optimización de Departments (Cubre la relación con Locations)
CREATE INDEX hr.idx_dept_loc_name ON hr.departments(location_id, department_name, department_id);

-- 3. Optimizaciones de Job History (Cubre la relación con el historial de trabajos)
CREATE INDEX hr.idx_jh_emp_job ON hr.job_history(employee_id, job_id);


-- ============================================================
-- PASO 4: Aplicar Optimización 2 — Crear una vista de reportes pre-unificada
-- ============================================================

-- Optimización 2
CREATE OR REPLACE VIEW hr.vw_department_metrics AS
SELECT d.department_name, l.city, count(e.employee_id) as total_employees, avg(e.salary)
as avg_salary
FROM hr.employees e
JOIN hr.departments d ON e.department_id = d.department_id
JOIN hr.locations l ON d.location_id = l.location_id
JOIN hr.job_history jh ON e.employee_id = jh.employee_id
GROUP BY d.department_name, l.city;


-- ============================================================
-- PASO 5: Generar plan de ejecución sobre la nueva vista (DESPUÉS)
-- ============================================================

-- Paso 3: Ejecutar Explain Plan sobre la nueva Vista
EXPLAIN PLAN FOR
SELECT * FROM hr.vw_department_metrics
ORDER BY avg_salary DESC;


-- ============================================================
-- PASO 6: Ver el plan de ejecución optimizado (DESPUÉS de la optimización)
-- ============================================================

-- Paso 4: Ver el plan de ejecución optimizado
-- Esperado: INDEX FULL SCAN / INDEX RANGE SCAN reemplazando TABLE ACCESS FULL
-- Costo reducido de 10 a 6, todas las uniones ahora usan índices
SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY);