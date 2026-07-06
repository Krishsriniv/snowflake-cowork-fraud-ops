-- ============================================================
-- Fraud Ops with Snowflake CoWork
-- Companion SQL script for Agentic AI Series, Part 24
-- ============================================================

-- ------------------------------------------------------------
-- Step 1. Database, schema, and tables
-- ------------------------------------------------------------

create database fraud_ops_db;
create or replace schema fraud_ops_db.core;
use database fraud_ops_db;
use schema core;

create or replace table customers (
    customer_id integer,
    full_name varchar,
    signup_date date,
    risk_tier varchar,
    home_country varchar
);

create or replace table merchants (
    merchant_id integer,
    merchant_name varchar,
    category varchar,
    country varchar,
    chargeback_rate float
);

create or replace table transactions (
    transaction_id integer,
    customer_id integer,
    merchant_id integer,
    transaction_ts timestamp,
    amount_usd float,
    transaction_country varchar,
    is_flagged boolean
);

-- ------------------------------------------------------------
-- Step 2. Synthetic data load
-- ------------------------------------------------------------

insert into customers
select
    seq4() as customer_id,
    'Customer ' || seq4() as full_name,
    dateadd(day, -uniform(30, 1000, random()), current_date()) as signup_date,
    case uniform(1, 10, random())
        when 1 then 'high' when 2 then 'high'
        when 3 then 'medium' when 4 then 'medium' when 5 then 'medium'
        else 'low'
    end as risk_tier,
    case uniform(1, 5, random())
        when 1 then 'US' when 2 then 'IN' when 3 then 'GB'
        when 4 then 'AE' else 'SG'
    end as home_country
from table(generator(rowcount => 500));

insert into merchants
select
    seq4() as merchant_id,
    'Merchant ' || seq4() as merchant_name,
    case uniform(1, 6, random())
        when 1 then 'electronics' when 2 then 'travel' when 3 then 'gaming'
        when 4 then 'grocery' when 5 then 'apparel' else 'crypto_exchange'
    end as category,
    case uniform(1, 5, random())
        when 1 then 'US' when 2 then 'IN' when 3 then 'GB'
        when 4 then 'AE' else 'SG'
    end as country,
    round(uniform(0, 25, random()) / 100.0, 4) as chargeback_rate
from table(generator(rowcount => 80));

insert into transactions
select
    seq4() as transaction_id,
    uniform(1, 500, random()) as customer_id,
    uniform(1, 80, random()) as merchant_id,
    dateadd(second, -uniform(1, 5000000, random()), current_timestamp()) as transaction_ts,
    round(uniform(500, 250000, random()) / 100.0, 2) as amount_usd,
    case uniform(1, 5, random())
        when 1 then 'US' when 2 then 'IN' when 3 then 'GB'
        when 4 then 'AE' else 'SG'
    end as transaction_country,
    uniform(1, 100, random()) <= 6 as is_flagged
from table(generator(rowcount => 20000));

-- ------------------------------------------------------------
-- Step 3. Semantic View
-- ------------------------------------------------------------

create or replace semantic view fraud_ops_sv
    tables (
        customers as customers
            primary key (customer_id)
            with synonyms ('clients', 'account holders')
            comment = 'Customer accounts and risk classification',
        merchants as merchants
            primary key (merchant_id)
            with synonyms ('vendors', 'sellers')
            comment = 'Merchant accounts and historical chargeback behavior',
        transactions as transactions
            primary key (transaction_id)
            with synonyms ('payments', 'charges')
            comment = 'Individual payment transactions'
    )
    relationships (
        txn_to_customer as transactions (customer_id) references customers (customer_id),
        txn_to_merchant as transactions (merchant_id) references merchants (merchant_id)
    )
    facts (
        transactions.amount_usd as amount_usd,
        transactions.is_flagged as is_flagged,
        merchants.chargeback_rate as chargeback_rate
    )
    dimensions (
        customers.risk_tier as risk_tier,
        customers.home_country as home_country,
        merchants.category as category,
        merchants.country as country,
        transactions.transaction_country as transaction_country,
        transactions.transaction_ts as transaction_ts
    )
    metrics (
        transactions.total_volume as sum(transactions.amount_usd)
            comment = 'Total transaction value',
        transactions.flagged_count as sum(transactions.is_flagged::integer)
            comment = 'Count of flagged transactions',
        transactions.total_count as count(transactions.transaction_id)
            comment = 'Total number of transactions',
        flagged_rate as transactions.flagged_count / transactions.total_count
            comment = 'Share of transactions flagged — derived metric across base metrics'
    );


-- ------------------------------------------------------------
-- Step 4. Action tool: escalation table and procedure
-- ------------------------------------------------------------

create or replace table escalations (
    escalation_id integer autoincrement,
    transaction_id integer,
    escalated_by varchar,
    escalation_reason varchar,
    escalated_at timestamp default current_timestamp()
);

create or replace procedure escalate_transaction(
    transaction_id integer,
    reason varchar
)
returns varchar
language sql
as
$$
begin
    insert into escalations (transaction_id, escalated_by, escalation_reason)
    values (:transaction_id, current_user(), :reason);
    return 'Transaction ' || :transaction_id || ' escalated.';
end;
$$;

-- ------------------------------------------------------------
-- Step 5. Sanity check. Confirms the Semantic View resolves before wiring it into an agent.
-- ------------------------------------------------------------

select * from semantic_view(
    fraud_ops_sv
    dimensions merchants.category, customers.risk_tier
    metrics transactions.total_volume, transactions.flagged_count, flagged_rate
)
order by flagged_rate desc;