# CarryBee Express — Operations Analytics

CSE438 Business Intelligence · Fall 2026 · Section 64_D · Daffodil International University

Group project on the CarryBee Data Analyst Technical Assessment datasets (fictitious case data): six SQL questions answered in PostgreSQL, and an interactive operations dashboard for city-level performance.

## Live dashboard

**Live link:** https://cse438-carrybee-ops-dashboard.vercel.app

**Presentation video:** https://drive.google.com/drive/folders/12UYWES2QeFiztMpuGNHEunlDoDTeGsMz?usp=sharing

The dashboard is a single static page (`index.html`, HTML + CSS + JavaScript, no build step). Open it locally by double-clicking the file.

| Page | What it shows |
|---|---|
| Overview | Total orders, delivery success rate, daily average return ratio, SLA breaches, status mix, daily trends, performance by delivery city |
| Cities & lanes | Pickup × delivery lane matrix, SLA by lane type, aging vs SLA, delivery network map, breach rate by city |
| Delivery men | Return watchlist (tenure > 30 days, returns > 20%), top 3 per city, sortable leaderboard |
| Exceptions | City changes and unreachable-customer holds, searchable city-change case list |
| SQL answers | The fixed PostgreSQL answers to Q1–Q6 |

Filters: pickup city, delivery city, final status, SLA type and closing date.

## SQL (Task 1)

`sql/CarryBee_SQL_Solutions.sql` holds the schema, data-quality checks and one commented query per question. Every answer was also re-computed independently in Python pandas.

| Q | Answer |
|---|---|
| Q1 | Delivery success rate 67.57% · daily average return ratio 28.55% · 282 orders breached SLA |
| Q2 | 22 customers received more than one order in the last 7 days |
| Q3 | 66 customers received an order outside their registered city |
| Q4 | Top 3 delivery men per delivery city (36 rows) |
| Q5 | 32 of 48 delivery men have tenure > 30 days and return ratio > 20% |
| Q6 | 111 city-change orders, 26 of them returned |

SLA rule: 24 h when pickup and delivery city match, 48 h otherwise, measured from pickup to the final closing time.

## Team

- Abdullah Rubab
- Nushamd-A-Shawmeem
- Nusnath-A-Shawneen
