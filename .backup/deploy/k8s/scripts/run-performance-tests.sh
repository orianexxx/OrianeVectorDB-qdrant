#!/bin/bash
set -e

# Automated Performance Testing Suite Runner
# This script runs comprehensive performance tests for Qdrant deployments
# Usage: ./run-performance-tests.sh [OPTIONS]

# Default configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${SCRIPT_DIR}/configs"
QDRANT_URL="${QDRANT_URL:-http://localhost:6333}"
QDRANT_KEY="${QDRANT_KEY:-}"
TEST_TYPE="${TEST_TYPE:-benchmark}"
CLEANUP="${CLEANUP:-true}"
REPORTS_DIR="${SCRIPT_DIR}/reports"

# Create reports directory
mkdir -p "${REPORTS_DIR}"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Logging functions
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Check dependencies
check_dependencies() {
    log_info "Checking dependencies..."
    
    if ! command -v python3 &> /dev/null; then
        log_error "python3 is required but not installed"
        exit 1
    fi
    
    # Check if virtual environment exists or create one
    if [ ! -d "${SCRIPT_DIR}/venv" ]; then
        log_info "Creating virtual environment..."
        python3 -m venv "${SCRIPT_DIR}/venv"
    fi
    
    # Activate virtual environment
    source "${SCRIPT_DIR}/venv/bin/activate"
    
    # Install/upgrade dependencies
    log_info "Installing dependencies..."
    pip install -q -r "${SCRIPT_DIR}/requirements.txt"
    
    log_success "Dependencies checked and installed"
}

# Test Qdrant connectivity
test_connectivity() {
    log_info "Testing Qdrant connectivity to ${QDRANT_URL}..."
    
    if command -v curl &> /dev/null; then
        if curl -s -f "${QDRANT_URL}/collections" > /dev/null; then
            log_success "Qdrant is accessible"
        else
            log_error "Cannot connect to Qdrant at ${QDRANT_URL}"
            exit 1
        fi
    else
        log_warning "curl not available, skipping connectivity test"
    fi
}

# Run load test with configuration
run_load_test() {
    local config_file="$1"
    local test_name="$2"
    local report_file="${REPORTS_DIR}/${test_name}-$(date +%Y%m%d-%H%M%S).json"
    
    log_info "Running load test: ${test_name}"
    log_info "Configuration: ${config_file}"
    log_info "Report: ${report_file}"
    
    python3 "${SCRIPT_DIR}/loadtest.py" \
        --config "${config_file}" \
        --target-url "${QDRANT_URL}" \
        --api-key "${QDRANT_KEY}" \
        --output-report "${report_file}" \
        ${CLEANUP:+--cleanup}
    
    if [ $? -eq 0 ]; then
        log_success "Load test completed: ${test_name}"
        echo "${report_file}"
    else
        log_error "Load test failed: ${test_name}"
        return 1
    fi
}

# Run benchmark suite
run_benchmark_suite() {
    log_info "Running benchmark suite..."
    
    local benchmark_report="${REPORTS_DIR}/benchmark-suite-$(date +%Y%m%d-%H%M%S).json"
    
    python3 "${SCRIPT_DIR}/loadtest.py" \
        --benchmark \
        --vector-sizes "128,256,512,768,1024,1536" \
        --target-url "${QDRANT_URL}" \
        --api-key "${QDRANT_KEY}" \
        --output-report "${benchmark_report}" \
        --concurrent-workers 10 \
        --iterations 50000 \
        ${CLEANUP:+--cleanup}
    
    if [ $? -eq 0 ]; then
        log_success "Benchmark suite completed"
        echo "${benchmark_report}"
    else
        log_error "Benchmark suite failed"
        return 1
    fi
}

# Run regression test
run_regression_test() {
    local config_file="$1"
    local baseline_file="$2"
    local test_name="$3"
    
    log_info "Running regression test: ${test_name}"
    
    local regression_report="${REPORTS_DIR}/regression-${test_name}-$(date +%Y%m%d-%H%M%S).json"
    
    python3 "${SCRIPT_DIR}/performance-regression.py" \
        --test \
        --config "${config_file}" \
        --baseline-file "${baseline_file}" \
        --output-report "${regression_report}"
    
    local exit_code=$?
    
    if [ ${exit_code} -eq 0 ]; then
        log_success "Regression test passed: ${test_name}"
    elif [ ${exit_code} -eq 1 ]; then
        log_error "Regression test failed: ${test_name} - Performance regression detected!"
    else
        log_error "Regression test error: ${test_name}"
    fi
    
    return ${exit_code}
}

# Create baseline
create_baseline() {
    local config_file="$1"
    local baseline_name="$2"
    
    log_info "Creating baseline: ${baseline_name}"
    
    python3 "${SCRIPT_DIR}/performance-regression.py" \
        --baseline \
        --config "${config_file}" \
        --baseline-name "${baseline_name}"
    
    if [ $? -eq 0 ]; then
        log_success "Baseline created: ${baseline_name}"
    else
        log_error "Failed to create baseline: ${baseline_name}"
        return 1
    fi
}

# Display usage
usage() {
    cat << EOF
Usage: $0 [OPTIONS]

OPTIONS:
    -h, --help              Show this help message
    -u, --url URL           Qdrant URL (default: http://localhost:6333)
    -k, --key KEY           Qdrant API key
    -t, --type TYPE         Test type: benchmark, load, regression, baseline (default: benchmark)
    -c, --config FILE       Configuration file for load/regression tests
    -b, --baseline FILE     Baseline file for regression tests
    -n, --name NAME         Name for baseline creation
    --no-cleanup           Don't cleanup test collections after completion
    --reports-dir DIR      Directory for test reports (default: ./reports)

EXAMPLES:
    # Run benchmark suite
    $0 --type benchmark

    # Run specific load test
    $0 --type load --config configs/benchmark-medium-vectors.json

    # Create baseline
    $0 --type baseline --config configs/benchmark-medium-vectors.json --name "medium-vectors-v1"

    # Run regression test
    $0 --type regression --config configs/benchmark-medium-vectors.json --baseline baselines/medium-vectors-v1.json

ENVIRONMENT VARIABLES:
    QDRANT_URL             Qdrant server URL
    QDRANT_KEY             Qdrant API key
    TEST_TYPE              Default test type
    CLEANUP                Cleanup test collections (true/false)

EOF
}

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -h|--help)
            usage
            exit 0
            ;;
        -u|--url)
            QDRANT_URL="$2"
            shift 2
            ;;
        -k|--key)
            QDRANT_KEY="$2"
            shift 2
            ;;
        -t|--type)
            TEST_TYPE="$2"
            shift 2
            ;;
        -c|--config)
            CONFIG_FILE="$2"
            shift 2
            ;;
        -b|--baseline)
            BASELINE_FILE="$2"
            shift 2
            ;;
        -n|--name)
            BASELINE_NAME="$2"
            shift 2
            ;;
        --no-cleanup)
            CLEANUP=false
            shift
            ;;
        --reports-dir)
            REPORTS_DIR="$2"
            mkdir -p "${REPORTS_DIR}"
            shift 2
            ;;
        *)
            log_error "Unknown option: $1"
            usage
            exit 1
            ;;
    esac
done

# Main execution
main() {
    log_info "Starting Qdrant Performance Testing Suite"
    log_info "Target URL: ${QDRANT_URL}"
    log_info "Test Type: ${TEST_TYPE}"
    log_info "Reports Directory: ${REPORTS_DIR}"
    
    # Setup
    check_dependencies
    test_connectivity
    
    # Activate virtual environment
    source "${SCRIPT_DIR}/venv/bin/activate"
    
    case "${TEST_TYPE}" in
        benchmark)
            run_benchmark_suite
            ;;
        load)
            if [ -z "${CONFIG_FILE}" ]; then
                log_error "Configuration file is required for load tests"
                exit 1
            fi
            run_load_test "${CONFIG_FILE}" "custom-load-test"
            ;;
        regression)
            if [ -z "${CONFIG_FILE}" ] || [ -z "${BASELINE_FILE}" ]; then
                log_error "Configuration file and baseline file are required for regression tests"
                exit 1
            fi
            run_regression_test "${CONFIG_FILE}" "${BASELINE_FILE}" "custom-regression"
            ;;
        baseline)
            if [ -z "${CONFIG_FILE}" ]; then
                log_error "Configuration file is required for baseline creation"
                exit 1
            fi
            if [ -z "${BASELINE_NAME}" ]; then
                BASELINE_NAME="baseline-$(date +%Y%m%d-%H%M%S)"
            fi
            create_baseline "${CONFIG_FILE}" "${BASELINE_NAME}"
            ;;
        all)
            log_info "Running comprehensive test suite..."
            
            # Run benchmark
            run_benchmark_suite
            
            # Run individual load tests
            for config in "${CONFIG_DIR}"/benchmark-*.json; do
                if [ -f "${config}" ]; then
                    test_name=$(basename "${config}" .json)
                    run_load_test "${config}" "${test_name}"
                fi
            done
            
            log_success "Comprehensive test suite completed"
            ;;
        *)
            log_error "Unknown test type: ${TEST_TYPE}"
            log_error "Valid types: benchmark, load, regression, baseline, all"
            exit 1
            ;;
    esac
    
    log_success "Performance testing completed!"
    log_info "Reports available in: ${REPORTS_DIR}"
}

# Execute main function
main
