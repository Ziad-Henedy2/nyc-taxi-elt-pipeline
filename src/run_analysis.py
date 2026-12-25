"""Run sql/fee_analysis.sql on the star schema and save the output to docs/fee_analysis.txt.

The statements that build tables run first, in order. The questions only read those tables,
so they run at the same time, each on its own connection.

Usage (from the project root):
    python src/run_analysis.py
"""
from concurrent.futures import ThreadPoolExecutor

from check_clean import table
from db import PROJECT_DIR, connect
from run_sql import load_statements

SQL_FILE = PROJECT_DIR / "sql" / "fee_analysis.sql"
OUTPUT = PROJECT_DIR / "docs" / "fee_analysis.txt"
QUESTIONS_AT_ONCE = 2


def ask(question):
    comments, body = question
    con = connect()
    try:
        with con, con.cursor() as cur:
            cur.execute("SET LOCAL work_mem = '128MB'")
            return table(cur, "\n".join(comments), body)[1]
    finally:
        con.close()


def main():
    statements = load_statements(SQL_FILE)
    questions = [s for s in statements if s[1].lstrip().upper().startswith(("SELECT", "WITH"))]
    con = connect()
    with con, con.cursor() as cur:
        for statement in statements:
            if statement not in questions:
                cur.execute(statement[1])
    con.close()

    with ThreadPoolExecutor(QUESTIONS_AT_ONCE) as pool:
        lines = [line for answer in pool.map(ask, questions) for line in answer]
    print("\n".join(lines))
    OUTPUT.write_text("\n".join(lines) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
