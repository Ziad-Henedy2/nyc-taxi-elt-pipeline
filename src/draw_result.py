"""Draw the weekly change in speed as docs/speed_change.svg, from question A7 in docs/fee_analysis.txt.

Usage (from the project root, after src/run_analysis.py):
    python src/draw_result.py
"""
import re
from datetime import date, timedelta
from pathlib import Path

DOCS = Path(__file__).resolve().parent.parent / "docs"
PERIODS = {"1": date(2024, 12, 1), "2": date(2025, 1, 5)}  # first day of week 1, as in sql/fee_analysis.sql (A1)
FEE_START = date(2025, 1, 5)
SERIES = [("Fee zone", "#257de0"), ("Other trips", "#f47230")]
INK, MUTED, GRID = "#191919", "#666666", "#e4e4e4"
WIDTH, HEIGHT = 860, 400
LEFT, RIGHT, TOP, BOTTOM = 60, 715, 92, 340
HIGH, LOW = 6, -8


def read_weeks():
    """[(first day of the week, change in the fee zone, change of the other trips)] per period."""
    section = (DOCS / "fee_analysis.txt").read_text(encoding="utf-8").split("A7:")[1].split("A8:")[0]
    rows = re.findall(r"^ *(\d)\) .*? +(\d+) +(-?[\d.]+) +(-?[\d.]+) +-?[\d.]+$", section, re.MULTILINE)
    weeks = {period: [] for period in PERIODS}
    for period, week, zone, other in rows:
        weeks[period].append((PERIODS[period] + timedelta(weeks=int(week) - 1), float(zone), float(other)))
    return weeks


def x(day):
    first, last = PERIODS["1"] - timedelta(days=3), PERIODS["2"] + timedelta(weeks=6, days=3)
    return round(LEFT + (RIGHT - LEFT) * (day - first).days / (last - first).days, 1)


def y(value):
    return round(TOP + (BOTTOM - TOP) * (HIGH - value) / (HIGH - LOW), 1)


def text(at_x, at_y, content, color=MUTED, size=13, anchor="start", weight="normal"):
    return f'<text x="{at_x}" y="{at_y}" fill="{color}" font-size="{size}" text-anchor="{anchor}" font-weight="{weight}">{content}</text>'


def signed(value):
    return f"{value:+g}%".replace("-", "\u2212")


def main():
    weeks = read_weeks()
    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {WIDTH} {HEIGHT}" font-family="Segoe UI, Helvetica, Arial, sans-serif" role="img">',
        "<title>Weekly change in median taxi speed, fee zone and other trips</title>",
        f'<rect width="{WIDTH}" height="{HEIGHT}" fill="#ffffff"/>',
        text(20, 30, "Speed held up better in the fee zone after the fee started", INK, 18, weight="600"),
        text(20, 52, "Median speed against the same week one year earlier, trips of 1 to 3 miles, without Flex Fare"),
    ]
    for value in range(LOW, HIGH + 1, 2):
        parts.append(f'<line x1="{LEFT}" x2="{RIGHT}" y1="{y(value)}" y2="{y(value)}" stroke="{MUTED if value == 0 else GRID}"/>')
        parts.append(text(LEFT - 8, y(value) + 4, signed(value) if value else "0%", size=12, anchor="end"))
    parts.append(f'<line x1="{x(FEE_START) - 14}" x2="{x(FEE_START) - 14}" y1="{TOP - 12}" y2="{BOTTOM}" stroke="{MUTED}" stroke-width="1.5" stroke-dasharray="6 4"/>')
    parts.append(text(x(FEE_START) - 8, TOP - 4, "Fee starts 5 Jan 2025", INK, 12))
    for rows in weeks.values():
        for day, *_ in rows:
            parts.append(text(x(day), BOTTOM + 20, f"{day.day} {day:%b}", size=12, anchor="middle"))
    parts.append(text(LEFT, BOTTOM + 44, "First day of the week, winter 2024-25. The two weeks around Christmas and New Year are left out.", size=12))
    for column, (name, color) in reversed(list(enumerate(SERIES, start=1))):
        for rows in weeks.values():
            points = [(x(row[0]), y(row[column])) for row in rows]
            path = " ".join(f"{px},{py}" for px, py in points)
            parts.append(f'<polyline points="{path}" fill="none" stroke="{color}" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>')
            parts += [f'<circle cx="{px}" cy="{py}" r="4.5" fill="{color}" stroke="#ffffff" stroke-width="2"/>' for px, py in points]
        last = weeks["2"][-1]
        parts.append(text(x(last[0]) + 14, y(last[column]) + 4, f"{name} {signed(last[column])}", INK, 13, weight="600"))
    (DOCS / "speed_change.svg").write_text("\n".join(parts + ["</svg>"]) + "\n", encoding="utf-8")
    print(f"{sum(map(len, weeks.values()))} weeks drawn in docs/speed_change.svg")


if __name__ == "__main__":
    main()
