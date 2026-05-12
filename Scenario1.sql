-- ============================================================
-- Project:     Multicloud Database Operations
-- Scenario:    Scenario 1 - Security & Audit
-- Authors:     Nestor Perez, Emilio Guzman, Bryan Meza
-- Date:        2026-05-09
-- Description: Implementa medidas de seguridad y auditoría en el
--              esquema HR: secuencia de auditoría, tabla de logs,
--              política FGA para acceso a la columna SALARY, tabla
--              y disparador de rastreo de inicios de sesión fuera
--              de horario, usuario de aplicación de bajos privilegios,
--              vista segura de EMPLOYEES, disparador de cambios de
--              salario y concesión de acceso a la vista para app_user.
-- Environment: AWS Production
-- ============================================================


-- ============================================================
-- PASO 1: Crear la secuencia para los IDs de auditoría
-- ============================================================

-- Crea la secuencia para los IDs de auditoría
CREATE SEQUENCE hr.salary_audit_seq START WITH 1 INCREMENT BY 1;


-- ============================================================
-- PASO 2: Crear la tabla de log de auditoría para cambios salariales
-- ============================================================

-- Creación de tabla para almacenar los valores de salario antiguos/nuevos
CREATE TABLE hr.salary_audit_log (
    audit_id    NUMBER PRIMARY KEY,
    employee_id NUMBER,
    old_salary  NUMBER,
    new_salary  NUMBER,
    acting_user VARCHAR2(50),
    action_date TIMESTAMP
);


-- ============================================================
-- PASO 3: Crear política de Auditoría de Grano Fino (FGA) en la columna SALARY
-- ============================================================

-- Política 1, Auditar el acceso a la columna SALARY
BEGIN
    DBMS_FGA.ADD_POLICY(
        object_schema   => 'HR',
        object_name     => 'EMPLOYEES',
        policy_name     => 'AUDIT_SALARY_COLUMN',
        audit_column    => 'SALARY',
        statement_types => 'SELECT'
    );
END;
/


-- ============================================================
-- PASO 4: Crear tabla y trigger para el rastreo de inicios de sesión fuera de horario
-- ============================================================

-- Crear una tabla para contener los registros fuera de horario
CREATE TABLE hr.after_hours_logins (
    username   VARCHAR2(50),
    logon_time TIMESTAMP
);

-- Crear un trigger para capturar el evento
CREATE OR REPLACE TRIGGER trg_audit_after_hours
AFTER LOGON ON DATABASE
BEGIN
    IF TO_CHAR(SYSDATE, 'HH24:MI') NOT BETWEEN '08:00' AND '18:00' THEN
        INSERT INTO hr.after_hours_logins (username, logon_time)
        VALUES (SYS_CONTEXT('USERENV', 'SESSION_USER'), SYSTIMESTAMP);
    END IF;
END;
/


-- ============================================================
-- PASO 5: Crear el usuario de aplicación de bajos privilegios
-- ============================================================

-- Crear el usuario de aplicación de bajos privilegios
CREATE USER app_user IDENTIFIED BY "UserPass2026!";
GRANT CREATE SESSION TO app_user;


-- ============================================================
-- PASO 6: Crear vista segura y trigger de cambio de salario
-- ============================================================

-- Vista segura: expone solo columnas no sensibles (sin SALARY)
CREATE OR REPLACE VIEW hr.vw_employees_safe AS
SELECT employee_id, first_name, last_name, email, phone_number, hire_date, job_id,
       department_id
FROM hr.employees;

-- trigger para auditar cualquier UPDATE en la columna SALARY
CREATE OR REPLACE TRIGGER hr.trg_audit_salary_changes
AFTER UPDATE OF salary ON hr.employees
FOR EACH ROW
BEGIN
    INSERT INTO hr.salary_audit_log (
        audit_id, employee_id, old_salary, new_salary, acting_user, action_date
    ) VALUES (
        hr.salary_audit_seq.NEXTVAL,
        :NEW.employee_id,
        :OLD.salary,
        :NEW.salary,
        SYS_CONTEXT('USERENV', 'SESSION_USER'),
        SYSTIMESTAMP
    );
END;
/


-- ============================================================
-- PASO 7: Otorgar acceso ÚNICAMENTE a la vista segura, no a la tabla base
-- ============================================================

-- Otorgar acceso ÚNICAMENTE a la vista segura, no a la tabla base
GRANT SELECT ON hr.vw_employees_safe TO app_user;