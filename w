# Звіт до лабораторної роботи № 5

## 1. Мета роботи

Навчитися проєктувати схему реляційної бази даних SQLite з обмеженнями цілісності (`CHECK`, `NOT NULL`, індекси), реалізовувати патерн Repository на стандартному модулі `sqlite3` із параметризованими SQL-запитами, створювати консольний інтерфейс (CLI) через `argparse`, писати модульні тести за допомогою `pytest`, а також ознайомитися з декларативним підходом SQLAlchemy ORM.

## 2. Постановка задачі

- **Предметна область:** консольний каталог завдань (Task Tracker) зі збереженням стану у файл бази даних SQLite.
- **Формат даних і поля таблиці `tasks`:**
  - `id` (`INTEGER PRIMARY KEY AUTOINCREMENT`) — унікальний ідентифікатор;
  - `title` (`TEXT NOT NULL`) — назва завдання (1–200 символів);
  - `description` (`TEXT NOT NULL DEFAULT ''`) — опис завдання (до 4000 символів);
  - `priority` (`INTEGER NOT NULL`) — пріоритет (`1`, `2` або `3`);
  - `status` (`TEXT NOT NULL`) — статус виконання (`todo`, `in_progress`, `done`);
  - `due_date` (`TEXT NULL`) — кінцевий термін у форматі ISO `YYYY-MM-DD` або `NULL`;
  - `created_at`, `updated_at` (`TEXT NOT NULL`) — часові мітки у форматі UTC ISO-8601.
- **Правила валідації:** відхилення порожніх або задовгих рядків, перевірка типів (зокрема заборона `bool` там, де очікується `int`), нормалізація регістру статусу, валідація календарної коректності дати через `date.fromisoformat()`. Усі помилки вводу генерують виняток `TaskValidationError`.
- **Очікувані команди CLI:** підтримка прапорця `--database` та підкоманд `init`, `seed`, `add`, `list` (з фільтрами `--status`, `--priority`, `--search`), `show`, `update` (з прапорцем `--clear-due-date`), `delete`, `stats`.

## 3. Схема SQLite

```sql
CREATE TABLE IF NOT EXISTS tasks (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    title TEXT NOT NULL CHECK(length(trim(title)) > 0),
    description TEXT NOT NULL DEFAULT '',
    priority INTEGER NOT NULL CHECK(priority IN (1, 2, 3)),
    status TEXT NOT NULL CHECK(status IN ('todo', 'in_progress', 'done')),
    due_date TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_tasks_status ON tasks(status);
CREATE INDEX IF NOT EXISTS idx_tasks_priority ON tasks(priority);
```

## 4. Архітектура

```mermaid
flowchart LR
    A[CLI] --> B[TaskRepository]
    B --> C[sqlite3]
    C --> D[(SQLite)]
```

![Архітектура SQLite-каталогу завдань](diagrams/sqlite-task-architecture.svg)

Редаговані джерела:

- [Архітектура](diagrams/sqlite-task-architecture.mmd)
- [Транзакція](diagrams/sqlite-task-transaction.mmd)

## 5. Параметризовані запити

Приклад параметризованого `INSERT`-запиту в `TaskRepository.add_task()`:

```python
with self.connection:
    cursor = self.connection.execute(
        """
        INSERT INTO tasks (
            title, description, priority, status,
            due_date, created_at, updated_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?)
        """,
        (
            normalized_title,
            normalized_description,
            normalized_priority,
            normalized_status,
            normalized_due_date,
            timestamp,
            timestamp,
        ),
    )
```

**Чому дані не конкатенуються у SQL-рядок:**
Використання плейсхолдерів `?` (parameter binding) відокремлює структуру SQL-команди від користувацьких даних. Драйвер `sqlite3` передає значення як типізовані літерали, що повністю унеможливлює **SQL-ін'єкції** (наприклад, при пошуку рядків із лапками чи спецсимволами) та коректно обробляє `None` як `NULL`.

## 6. Реалізація CRUD

- **Створення (`add_task`):** валідує всі поля, генерує поточний час `utc_now()`, виконує `INSERT` у межах транзакції `with self.connection:` і повертає `int(cursor.lastrowid)`.
- **Читання одного запису (`get_task`):** перевіряє `task_id > 0`, виконує `SELECT ... WHERE id = ?` і перетворює `sqlite3.Row` у незмінний `@dataclass(frozen=True, slots=True)` об'єкт `Task` або повертає `None`.
- **Оновлення (`update_task`):** перевіряє існування запису, динамічно формує список `SET field = ?` лише для переданих аргументів (відмінних від маркера `_UNSET`), автоматично оновлює `updated_at` та виконує `UPDATE ... WHERE id = ?`.
- **Видалення (`delete_task`):** виконує `DELETE FROM tasks WHERE id = ?` та повертає `cursor.rowcount == 1`.
- **Список і статистика (`list_tasks`, `count_by_status`):** `list_tasks` комбінує умови фільтрації за статусом, пріоритетом і регістронезалежним пошуком `instr(lower(...), lower(?)) > 0`; `count_by_status` групує записи через `GROUP BY status` і гарантує наявність ключів `todo`, `in_progress`, `done` навіть за нульової кількості.

## 7. Результат CLI

Вивід реальних команд у терміналі:

```text
> python main.py --database .\data\lab5.db seed
Прикладові завдання завантажено з: C:\Users\admin\_KHNURE_Python_Lab\Lab5\data\seed_tasks.sql

> python main.py --database .\data\lab5.db list
ID | Назва | Пріоритет | Статус | Дедлайн
---+--------+------------+-----------+---------
1 | Зробити лабораторну SQL | 3 | in_progress | 2026-12-01
2 | Повторити транзакції | 2 | todo | 2026-12-03
3 | Перевірити пошук | 2 | done | -

> python main.py --database .\data\lab5.db update 1 --status done --clear-due-date
Оновлено завдання #1

> python main.py --database .\data\lab5.db stats
Статистика завдань:
todo: 1
in_progress: 0
done: 2
```

## 8. Тестування

Виконано збір та запуск автотестів:
- `python -m pytest --collect-only -q`
- `python -m pytest -v`

### Результат тестів

```text
19 passed in 0.45s
```
*(До встановлення `SQLAlchemy` базовий набір проходив із результатом `16 passed, 3 skipped`, після встановлення `SQLAlchemy` пройдено всі 19 тестів включно з ORM).*

Покриті сценарії:
- **normal case:** створення, отримання, оновлення та видалення завдань (`test_add_get_update_and_delete`);
- **invalid title:** відхилення порожньої назви, пробілів або рядка понад 200 символів;
- **invalid priority/status:** відхилення булевих значень (`True`/`False`), чисел поза `(1, 2, 3)` та невідомих статусів;
- **invalid due date:** відхилення некоректних календарних дат (наприклад, `2026-02-30`) або неправильного формату;
- **absent ID:** повернення `None` у `get_task` та `False` у `update_task`/`delete_task` для неіснуючого ID;
- **search with SQL-like text:** безпечний пошук рядків із символами `'`, `%`, `_` без порушення SQL-синтаксису;
- **update one field:** часткове оновлення лише одного переданого поля зі збереженням решти та зміною `updated_at`;
- **clear due date:** очищення дати виконання через передачу порожнього рядка або прапорця `--clear-due-date`;
- **count by status:** коректний підрахунок завдань із поверненням `0` для порожніх статусів.

## 9. Помилка й рішення

- **Помилка:** Під час першого запуску `python -m pytest -v` 3 тести (`test_optional_orm_reference_entrypoint_exposes_api` та тести `test_orm_repository.py`) були пропущені (`SKIPPED`) із повідомленням `could not import 'sqlalchemy'`, а при запуску `orm_demo.py` виникала помилка `MissingORMError: SQLAlchemy не встановлено`.
- **Діагностика:** Перевірка встановлених пакетів показала відсутність бібліотеки `SQLAlchemy` в оточенні Python 3.15.
- **Рішення:** Виконано встановлення пакета командою `python -m pip install -r requirements-orm.txt` (встановлено `SQLAlchemy 2.1.10`), після чого всі ORM-команди та 19 тестів `pytest` успішно пройшли.

## 10. Контрольні запитання

1. **Навіщо потрібні `CHECK`-обмеження на рівні БД, якщо валідація вже є в Python?**
   Валідація в Python захищає бізнес-логіку застосунку, але `CHECK`-обмеження гарантують цілісність даних у самій базі навіть тоді, коли записи змінюються напряму через SQL-скрипти або сторонні утиліти.
2. **Яку роль відіграють індекси `idx_tasks_status` та `idx_tasks_priority`?**
   Вони прискорюють пошук і фільтрацію у запитах із умовами `WHERE status = ?` або `WHERE priority = ?`, дозволяючи SQLite уникати повного сканування таблиці (Full Table Scan).
3. **Навіщо в `update_task` використано сигнальний об'єкт `_UNSET` замість `None`?**
   Значення `None` для поля `due_date` є валідним бізнес-значенням (означає очищення дедлайну), тому окремий маркер `_UNSET` дозволяє відрізнити «поле не передавали» від «поле потрібно встановити в `NULL`».

## 11. Висновок

У ході лабораторної роботи створено надійний репозиторій даних на базі `sqlite3` та `SQLAlchemy ORM` із суворою валідацією вхідних даних, транзакційністю та CLI-інтерфейсом.
- **Компроміс SQLite-файлів:** SQLite не потребує окремого сервера і зберігає всю БД в одному портативному файлі, що ідеально для локальних і вбудованих застосунків, проте має обмежену пропускну здатність при високій конкурентності одночасних операцій запису.
- **Компроміс індексів:** індекси значно прискорюють вибірку (`SELECT`), але займають додаткове місце на диску та трохи сповільнюють операції запису (`INSERT`, `UPDATE`, `DELETE`), оскільки потребують оновлення індексних структур.
- **Параметризовані запити:** вимагають передачі параметрів окремо від тексту запиту, але забезпечують захист від SQL-ін'єкцій та кешування планів виконання запитів.

## 12. Опційно: SQLAlchemy ORM

- **Встановлення залежностей:** виконано через `python -m pip install -r requirements-orm.txt` (встановлено `SQLAlchemy 2.1.10`).
- **Модель `TaskRecord`:** успадковується від `DeclarativeBase`, відображає таблицю `tasks` за допомогою типізованих анотацій `Mapped[...]` та `mapped_column(...)`, містить `CheckConstraint` для `priority` і `status`, а також індекси `idx_tasks_status` та `idx_tasks_priority`.
- **Різниця між `Engine` і `Session`:** `Engine` керує фізичним підключенням до бази даних та пулом з'єднань (`sqlite:///...`), тоді як `Session` реалізує патерн *Unit of Work*, відстежує стан ORM-об'єктів у пам'яті та керує транзакціями.
