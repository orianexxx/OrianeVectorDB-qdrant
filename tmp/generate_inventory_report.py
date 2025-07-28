import os

repo_root = "/home/quantium/labs/oriane/OrianeVectorDB-qdrant"
all_files_path = os.path.join(repo_root, "tmp/all_files.txt")
used_paths_raw_path = os.path.join(repo_root, "tmp/used_paths.raw")
commit_dates_path = os.path.join(repo_root, "tmp/file_commit_dates.csv")
inventory_csv_path = os.path.join(repo_root, "inventory-report.csv")
inventory_md_path = os.path.join(repo_root, "inventory-report.md")

# Load all files
all_files = set()
with open(all_files_path, "r") as f:
    for line in f:
        all_files.add(line.strip())

# Load used files
used_files = set()
with open(used_paths_raw_path, "r") as f:
    for line in f:
        used_files.add(line.strip())

# Load commit dates
file_commit_dates = {}
with open(commit_dates_path, "r") as f:
    next(f) # Skip header
    for line in f:
        parts = line.strip().split(",", 2)
        if len(parts) == 3:
            file_commit_dates[parts[0]] = {"created_at": parts[1], "modified_at": parts[2]}

# Categorize files
report_data = []
for fpath in sorted(list(all_files)):
    status = "NO_USED"
    if fpath in used_files:
        status = "USED"
    elif fpath.startswith(os.path.join(repo_root, "docs")) or fpath.endswith(".md"):
        status = "NO_USED" # Explicitly mark docs and md as NO_USED if not explicitly USED
    
    dates = file_commit_dates.get(fpath, {"created_at": "N/A", "modified_at": "N/A"})
    report_data.append({"path": fpath, "status": status, "created_at": dates["created_at"], "modified_at": dates["modified_at"]})

# Generate CSV report
with open(inventory_csv_path, "w") as f:
    f.write("path,status,created_at,modified_at\n")
    for item in report_data:
        f.write(f"{item["path"]},{item["status"]},{item["created_at"]},{item["modified_at"]}\n")

# Generate Markdown report
with open(inventory_md_path, "w") as f:
    f.write("# File Inventory Report\n\n")
    f.write("| Path | Status | Created At | Modified At |\n")
    f.write("|---|---|---|---|\n")
    for item in report_data:
        f.write(f"| {item["path"].replace(repo_root + "/", "")} | {item["status"]} | {item["created_at"]} | {item["modified_at"]} |\n")

print(f"Generated inventory-report.csv at {inventory_csv_path}")
print(f"Generated inventory-report.md at {inventory_md_path}")