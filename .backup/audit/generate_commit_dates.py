import os
import subprocess

repo_root = "/home/quantium/labs/oriane/OrianeVectorDB-qdrant"
all_files_path = os.path.join(repo_root, "tmp/all_files.txt")
commit_dates_path = os.path.join(repo_root, "tmp/file_commit_dates.csv")

with open(all_files_path, "r") as f:
    files = [line.strip() for line in f]

with open(commit_dates_path, "w") as outfile:
    outfile.write("file_path,created_at,modified_at\n")
    for file_path in files:
        created_at = "N/A"
        modified_at = "N/A"
        if os.path.isfile(file_path):
            try:
                # Get first commit date (created_at)
                result_created = subprocess.run(
                    ["git", "log", "--reverse", "-1", "--pretty=format:%ad", "--date=iso-strict", file_path],
                    capture_output=True, text=True, check=False, cwd=repo_root
                )
                if result_created.returncode == 0:
                    created_at = result_created.stdout.strip()

                # Get last commit date (modified_at)
                result_modified = subprocess.run(
                    ["git", "log", "-1", "--pretty=format:%ad", "--date=iso-strict", file_path],
                    capture_output=True, text=True, check=False, cwd=repo_root
                )
                if result_modified.returncode == 0:
                    modified_at = result_modified.stdout.strip()

                outfile.write(f"{file_path},{created_at},{modified_at}\n")
            except Exception as e:
                print(f"Error processing {file_path}: {e}")
                outfile.write(f"{file_path},N/A,N/A\n")
        else:
            outfile.write(f"{file_path},N/A,N/A\n")

print(f"Generated file_commit_dates.csv at {commit_dates_path}")
