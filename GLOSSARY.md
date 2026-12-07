# Student Checker

A teacher's pocket tool for running oral defenses of student work and recording how each student answered.

## Language

### Who and what is taught

**Subject**:
A course the teacher teaches, such as "Web development"; it owns its **Groups** and its **Works**.
_Avoid_: Course, discipline, предмет (in code)

**Group**:
A set of **Students** taking one **Subject** together, such as "21-1".
_Avoid_: Class, cohort

**Subgroup**:
An optional split of a **Group**, such as lab halves "21-1/1" and "21-1/2".
_Avoid_: Section, team

**Student**:
A person in a **Group** (and possibly a **Subgroup**) whose **Works** the teacher examines.
_Avoid_: Pupil, user

### What is examined

**Work**:
A piece of student work within a **Subject** that is defended orally; every Work is either a **Lab** or an **Individual Work**.
_Avoid_: Assignment, task

**Lab**:
A **Work** that every **Student** of the **Subject** does on the same task.
_Avoid_: Laboratory, practical

**Individual Work**:
The single non-**Lab** **Work** a **Subject** may have; it is shown after the **Lab Total** in the **Summary**.
_Avoid_: Individual, project, coursework

**Prepared Question**:
A question written in advance for a **Work** that the teacher can pick during a **Defense**.
_Avoid_: Template question, bank item

### The defense

**Defense**:
One sitting where the teacher questions one **Student** about one **Work** and records the **Asked Questions**, an optional **Defense Grade** and an optional **Defense Note**.
_Avoid_: Check, exam, attempt, защита (in code)

**Attempt Number**:
The order of a **Defense** among all **Defenses** of the same **Student** on the same **Work**, starting at 1.
_Avoid_: Try, retake count

**Asked Question**:
A question put to the **Student** during a **Defense**, either a **Prepared Question** or one written on the spot, together with its **Answer Result**.
_Avoid_: Item, entry

**Answer Result**:
How the **Student** answered one **Asked Question**: answered, half answered, not answered, or a score.
_Avoid_: Mark, status

**Defense Grade**:
An optional overall grade from 1 to 10 for a whole **Defense**.
_Avoid_: Total, final mark

**Defense Note**:
An optional free-text note about a whole **Defense**.
_Avoid_: Comment, remark

### Where results end up

**Subject Spreadsheet**:
The Google spreadsheet, or the set of sheets inside one, that holds a **Subject**'s lists of **Students**, **Works** and **Prepared Questions**, its **Journal** and its **Summary**; it is the master copy of that data.
_Avoid_: Database, export, file

**Journal**:
The list of every **Defense** of a **Subject**, one per row, including repeated **Defenses** of the same **Work**.
_Avoid_: Log, history

**Summary**:
A table of a **Subject** with **Students** as rows and, as columns, the **Labs**, then the **Lab Total**, then the **Individual Work**; each **Work** cell shows the latest **Defense** of that **Student** and its note lists every **Defense**.
_Avoid_: Pivot, gradebook, report

**Lab Total**:
A **Student**'s average over the **Lab** cells of the **Summary**.
_Avoid_: Overall, final grade, общая

**Final Grade**:
The grade the teacher sets by hand in a **Summary** cell after reviewing its **Defenses**; a new **Defense** replaces it and marks the cell for review again.
_Avoid_: Mark, result
