# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(':memory:')
c.execute('pragma foreign_keys=off')
c.execute('create table p(k integer primary key)')
c.execute('create table v(k references p)')
print(next(c.iterdump()))
c.execute('insert into v values(5)')
print(next(c.iterdump()))
c.close()
