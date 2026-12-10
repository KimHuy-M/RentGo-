"""Create demo accounts and published vehicles in a local development database.

    python -m backend.seed_demo

Uses DATABASE_URL. Safe to run again: existing demo accounts and vehicles are kept.
Fictional data for local demonstrations only. Never run against a shared or production database.
"""
import os

import psycopg

from backend.app import hasher

PASSWORD = os.getenv('RENTGO_DEMO_PASSWORD', 'RentGo-demo-2026')
ACCOUNTS = [
    ('+85510000001', 'Demo Admin', ['customer', 'admin']),
    ('+85510000002', 'Demo Owner', ['customer', 'owner']),
    ('+85510000003', 'Demo Customer', ['customer']),
]
VEHICLES = [
    ('motorcycle', 'Honda Click 125 (2023)', 'Phnom Penh, BKK1', '12.00', '0'),
    ('car', 'Toyota Camry (2019)', 'Phnom Penh, Toul Kork', '45.00', '10'),
    ('bicycle', 'Giant Escape city bike', 'Siem Reap, Old Market', '5.50', '0'),
    ('motorcycle', 'Yamaha NMAX 155', 'Siem Reap, Pub Street', '15.00', '20'),
]


def main():
    with psycopg.connect(os.environ['DATABASE_URL']) as c:
        c.execute('SET LOCAL search_path=rentgo,public')
        ids = {}
        for phone, name, roles in ACCOUNTS:
            row = c.execute('SELECT id FROM account WHERE phone=%s', (phone,)).fetchone()
            if row is None:
                row = c.execute('INSERT INTO account(phone,password_hash,display_name,uses_telegram) VALUES(%s,%s,%s,true) RETURNING id',
                                (phone, hasher.hash(PASSWORD), name)).fetchone()
            ids[name] = row[0]
            for role in roles:
                c.execute('INSERT INTO membership(person,role) VALUES(%s,%s) ON CONFLICT DO NOTHING', (row[0], role))
        owner, admin = ids['Demo Owner'], ids['Demo Admin']
        for category, name, location, rate, percent in VEHICLES:
            if c.execute('SELECT 1 FROM vehicle WHERE owner_id=%s AND name=%s', (owner, name)).fetchone():
                continue
            v = c.execute("INSERT INTO vehicle(owner_id,category,name,location,rate,listing) VALUES(%s,%s,%s,%s,%s,'published') RETURNING id",
                          (owner, category, name, location, rate)).fetchone()[0]
            c.execute("INSERT INTO fee_policy(vehicle_id,percent,state,reviewer,reviewed_at) VALUES(%s,%s,'approved',%s,now())", (v, percent, admin))
            c.execute("INSERT INTO listing_review(vehicle_id,admin_id,decision,reason) VALUES(%s,%s,'approved','Demo data')", (v, admin))
            for day in range(1, 8):
                c.execute("INSERT INTO hours VALUES(%s,%s,'pickup','07:00','19:00'),(%s,%s,'return','07:00','20:00')", (v, day, v, day))
    print('Demo accounts (password: %s):' % PASSWORD)
    for phone, name, roles in ACCOUNTS:
        print(f'  {name:14} {phone}  {", ".join(roles)}')


if __name__ == '__main__':
    main()
