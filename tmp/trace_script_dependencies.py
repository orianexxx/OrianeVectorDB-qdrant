import os
import re
import subprocess

repo_root = "/home/quantium/labs/oriane/OrianeVectorDB-qdrant"
used_paths_raw_path = os.path.join(repo_root, "tmp/used_paths.raw")

def load_used_files(file_path):
    with open(file_path, "r") as f:
        return set(line.strip() for line in f)

def save_used_files(file_path, used_files_set):
    with open(file_path, "w") as f:
        for fpath in sorted(list(used_files_set)):
            f.write(f"{fpath}\n")

current_used_files = load_used_files(used_paths_raw_path)
initial_used_count = len(current_used_files)

search_dirs = [
    os.path.join(repo_root, "scripts"),
    os.path.join(repo_root, "k8s/scripts")
]

# Add common deployment commands as patterns
search_patterns = [
    "kubectl", "kustomize", "helm", "aws", "curl", "python",
    "docker", "jq", "envsubst", "sed", "awk", "grep", "xargs"
]

# Add currently identified used files as patterns (escaped for regex)
for fpath in current_used_files:
    # Escape special regex characters in the file path
    escaped_fpath = re.escape(fpath)
    search_patterns.append(escaped_fpath)

# Build the grep command
# -r: recursive
# -E: extended regex
# -o: only matching part
# -h: no filename prefix
# -l: only filenames of matching files
# --include: only search in .sh, .py, .json files

# Use a temporary file for patterns to avoid command line length limits
patterns_file_path = os.path.join(repo_root, "tmp/grep_patterns.txt")
with open(patterns_file_path, "w") as f:
    for pattern in search_patterns:
        f.write(f"{pattern}\n")

grep_command = [
    "grep", "-r", "-E", "-l",
    "-f", patterns_file_path, # Read patterns from file
    "--include=*.sh", "--include=*.py", "--include=*.json",
]

grep_command.extend(search_dirs)

print(f"Searching for dependencies in scripts...\nCommand: {' '.join(grep_command)}")

try:
    result = subprocess.run(grep_command, capture_output=True, text=True, check=True, cwd=repo_root)
    found_scripts = result.stdout.strip().split('\n')
    
    newly_added_count = 0
    for script_path in found_scripts:
        if script_path and script_path not in current_used_files:
            current_used_files.add(script_path)
            newly_added_count += 1
    
    print(f"Found {newly_added_count} new USED scripts.")
    save_used_files(used_paths_raw_path, current_used_files)
    print(f"Updated used_paths.raw with {len(current_used_files)} files.")

except subprocess.CalledProcessError as e:
    print(f"Error during grep command: {e.stderr.strip()}")
except FileNotFoundError:
    print(f"grep command not found. Please ensure grep is installed and in PATH.")
