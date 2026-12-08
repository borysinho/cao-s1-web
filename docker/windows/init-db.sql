\getenv auth_password AUTH_DB_PASSWORD
\getenv events_password EVENTS_DB_PASSWORD
\getenv orders_password ORDERS_DB_PASSWORD
\getenv payments_password PAYMENTS_DB_PASSWORD
\getenv tickets_password TICKETS_DB_PASSWORD
\getenv checkin_password CHECKIN_DB_PASSWORD

CREATE ROLE auth_app LOGIN PASSWORD :'auth_password';
CREATE ROLE events_app LOGIN PASSWORD :'events_password';
CREATE ROLE orders_app LOGIN PASSWORD :'orders_password';
CREATE ROLE payments_app LOGIN PASSWORD :'payments_password';
CREATE ROLE tickets_app LOGIN PASSWORD :'tickets_password';
CREATE ROLE checkin_app LOGIN PASSWORD :'checkin_password';

CREATE DATABASE auth_db OWNER auth_app;
CREATE DATABASE events_db OWNER events_app;
CREATE DATABASE orders_db OWNER orders_app;
CREATE DATABASE payments_db OWNER payments_app;
CREATE DATABASE tickets_db OWNER tickets_app;
CREATE DATABASE checkin_db OWNER checkin_app;

REVOKE CONNECT ON DATABASE auth_db, events_db, orders_db, payments_db, tickets_db, checkin_db FROM PUBLIC;
