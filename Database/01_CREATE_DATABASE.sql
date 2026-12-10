/* =====================================================================
   Курсова робота «Надвеликі бази даних»
   Варіант 7 «Облік кадрів»
   01_CREATE_DATABASE.sql — створення OLTP-бази даних HR_OLTP
   ===================================================================== */
USE master;
GO

IF DB_ID(N'HR_OLTP') IS NOT NULL
BEGIN
    ALTER DATABASE HR_OLTP SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE HR_OLTP;
END
GO

-- Файли створюються в стандартній папці даних SQL Server.
-- Модель відновлення SIMPLE: під час генерації мільйона рядків журнал транзакцій не розростається.
-- Сортування Ukrainian_CI_AS: правильний порядок українських літер (і, ї, є, ґ) в ORDER BY.
CREATE DATABASE HR_OLTP COLLATE Ukrainian_CI_AS;
GO

ALTER DATABASE HR_OLTP SET RECOVERY SIMPLE;
GO
