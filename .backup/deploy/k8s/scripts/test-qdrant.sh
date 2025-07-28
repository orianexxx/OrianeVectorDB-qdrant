#!/bin/bash

# Test OrianeVectorDB/Qdrant deployment
# This script performs health checks, creates test collections, and runs performance benchmarks

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
CLUSTER_NAME="oriane-vectordb-cluster"
NAMESPACE="oriane-system"
QDRANT_HOST="localhost"
QDRANT_PORT="6333"
QDRANT_GRPC_PORT="6334"
TEST_COLLECTION="test_collection"
BENCHMARK_COLLECTION="benchmark_collection"
VECTOR_SIZE=1536

# Load environment variables
if [ -f ".env.k8s" ]; then
    source .env.k8s
    VECTOR_SIZE="${QDRANT_VECTOR_SIZE:-1536}"
    echo -e "${GREEN}✓${NC} Loaded configuration from .env.k8s"
else
    echo -e "${YELLOW}⚠${NC} .env.k8s not found, using default values"
fi

# Function to print status messages
print_status() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

# Function to check if command exists
command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# Check prerequisites
check_prerequisites() {
    print_status "Checking prerequisites..."
    
    if ! command_exists curl; then
        print_error "curl is not installed. Please install curl first."
        exit 1
    fi
    
    if ! command_exists jq; then
        print_warning "jq is not installed. JSON output will be raw."
        JQ_AVAILABLE=false
    else
        JQ_AVAILABLE=true
    fi
    
    if ! command_exists python3; then
        print_warning "python3 is not available. Some benchmarks may be skipped."
        PYTHON_AVAILABLE=false
    else
        PYTHON_AVAILABLE=true
    fi
    
    print_success "Prerequisites checked"
}

# Check if Qdrant is accessible
check_connectivity() {
    print_status "Checking Qdrant connectivity..."
    
    local max_attempts=30
    local attempt=1
    
    while [ $attempt -le $max_attempts ]; do
        if curl -s -f "http://$QDRANT_HOST:$QDRANT_PORT/health" >/dev/null 2>&1; then
            print_success "Qdrant is accessible at http://$QDRANT_HOST:$QDRANT_PORT"
            return 0
        fi
        
        print_status "Attempt $attempt/$max_attempts: Waiting for Qdrant to be ready..."
        sleep 2
        ((attempt++))
    done
    
    print_error "Qdrant is not accessible after $max_attempts attempts"
    print_status "Make sure port forwarding is active or run './k8s/scripts/deploy-local.sh'"
    exit 1
}

# Health checks
perform_health_checks() {
    print_status "Performing health checks..."
    
    # Check health endpoint
    local health_response
    health_response=$(curl -s "http://$QDRANT_HOST:$QDRANT_PORT/health")
    
    if [ "$health_response" = '{"status":"ok"}' ]; then
        print_success "Health check passed"
    else
        print_error "Health check failed: $health_response"
        return 1
    fi
    
    # Check readiness endpoint
    if curl -s -f "http://$QDRANT_HOST:$QDRANT_PORT/readiness" >/dev/null 2>&1; then
        print_success "Readiness check passed"
    else
        print_warning "Readiness check failed (may be normal during startup)"
    fi
    
    # Get cluster info
    print_status "Cluster information:"
    local cluster_info
    cluster_info=$(curl -s "http://$QDRANT_HOST:$QDRANT_PORT/cluster")
    
    if [ "$JQ_AVAILABLE" = true ]; then
        echo "$cluster_info" | jq '.'
    else
        echo "$cluster_info"
    fi
    
    # Get telemetry info
    print_status "Telemetry information:"
    local telemetry_info
    telemetry_info=$(curl -s "http://$QDRANT_HOST:$QDRANT_PORT/telemetry")
    
    if [ "$JQ_AVAILABLE" = true ]; then
        echo "$telemetry_info" | jq '.result | {
            collections: .collections,
            vectors: .vectors,
            memory_usage: .memory_usage_bytes
        }'
    else
        echo "$telemetry_info"
    fi
}

# List existing collections
list_collections() {
    print_status "Listing existing collections..."
    
    local collections_response
    collections_response=$(curl -s "http://$QDRANT_HOST:$QDRANT_PORT/collections")
    
    if [ "$JQ_AVAILABLE" = true ]; then
        local collection_count
        collection_count=$(echo "$collections_response" | jq '.result.collections | length')
        print_status "Found $collection_count existing collections:"
        echo "$collections_response" | jq -r '.result.collections[].name // empty' | while read -r collection; do
            echo "  - $collection"
        done
    else
        echo "$collections_response"
    fi
}

# Create test collection
create_test_collection() {
    print_status "Creating test collection '$TEST_COLLECTION'..."
    
    # Delete collection if it exists
    curl -s -X DELETE "http://$QDRANT_HOST:$QDRANT_PORT/collections/$TEST_COLLECTION" >/dev/null 2>&1 || true
    
    # Create new collection
    local create_response
    create_response=$(curl -s -X PUT "http://$QDRANT_HOST:$QDRANT_PORT/collections/$TEST_COLLECTION" \
        -H "Content-Type: application/json" \
        -d "{
            \"vectors\": {
                \"size\": $VECTOR_SIZE,
                \"distance\": \"Cosine\"
            },
            \"optimizers_config\": {
                \"default_segment_number\": 2
            },
            \"replication_factor\": 1
        }")
    
    if echo "$create_response" | grep -q '"status":"ok"'; then
        print_success "Test collection '$TEST_COLLECTION' created successfully"
    else
        print_error "Failed to create test collection: $create_response"
        return 1
    fi
    
    # Verify collection creation
    local collection_info
    collection_info=$(curl -s "http://$QDRANT_HOST:$QDRANT_PORT/collections/$TEST_COLLECTION")
    
    if [ "$JQ_AVAILABLE" = true ]; then
        echo "Collection details:"
        echo "$collection_info" | jq '.result'
    fi
}

# Insert test vectors
insert_test_vectors() {
    print_status "Inserting test vectors..."
    
    local num_vectors=100
    local batch_size=10
    local inserted=0
    
    for ((i=1; i<=num_vectors; i+=batch_size)); do
        local batch_end=$((i + batch_size - 1))
        if [ $batch_end -gt $num_vectors ]; then
            batch_end=$num_vectors
        fi
        
        # Generate batch of vectors
        local points_json="["
        for ((j=i; j<=batch_end; j++)); do
            if [ $j -gt $i ]; then
                points_json="$points_json,"
            fi
            
            # Generate random vector (simplified - using repeated values for testing)
            local vector="["
            for ((k=0; k<VECTOR_SIZE; k++)); do
                if [ $k -gt 0 ]; then
                    vector="$vector,"
                fi
                # Simple pattern: alternating values based on position
                local value=$(echo "scale=6; ($j + $k) * 0.001" | bc -l 2>/dev/null || echo "0.001")
                vector="$vector$value"
            done
            vector="$vector]"
            
            points_json="$points_json{
                \"id\": $j,
                \"vector\": $vector,
                \"payload\": {
                    \"text\": \"Test document $j\",
                    \"category\": \"test\",
                    \"batch\": $((i / batch_size + 1))
                }
            }"
        done
        points_json="$points_json]"
        
        # Insert batch
        local insert_response
        insert_response=$(curl -s -X PUT "http://$QDRANT_HOST:$QDRANT_PORT/collections/$TEST_COLLECTION/points" \
            -H "Content-Type: application/json" \
            -d "{\"points\": $points_json}")
        
        if echo "$insert_response" | grep -q '"status":"ok"'; then
            inserted=$((inserted + batch_end - i + 1))
            print_status "Inserted batch $((i / batch_size + 1)): vectors $i-$batch_end"
        else
            print_error "Failed to insert batch $((i / batch_size + 1)): $insert_response"
            return 1
        fi
    done
    
    print_success "Inserted $inserted test vectors"
    
    # Wait for indexing
    print_status "Waiting for indexing to complete..."
    sleep 3
    
    # Check collection stats
    local stats_response
    stats_response=$(curl -s "http://$QDRANT_HOST:$QDRANT_PORT/collections/$TEST_COLLECTION")
    
    if [ "$JQ_AVAILABLE" = true ]; then
        local point_count
        point_count=$(echo "$stats_response" | jq '.result.points_count // 0')
        print_success "Collection now contains $point_count points"
    fi
}

# Test search functionality
test_search() {
    print_status "Testing search functionality..."
    
    # Generate a query vector (similar pattern to inserted vectors)
    local query_vector="["
    for ((k=0; k<VECTOR_SIZE; k++)); do
        if [ $k -gt 0 ]; then
            query_vector="$query_vector,"
        fi
        local value=$(echo "scale=6; (1 + $k) * 0.001" | bc -l 2>/dev/null || echo "0.001")
        query_vector="$query_vector$value"
    done
    query_vector="$query_vector]"
    
    # Perform search
    local search_response
    search_response=$(curl -s -X POST "http://$QDRANT_HOST:$QDRANT_PORT/collections/$TEST_COLLECTION/points/search" \
        -H "Content-Type: application/json" \
        -d "{
            \"vector\": $query_vector,
            \"limit\": 5,
            \"with_payload\": true
        }")
    
    if echo "$search_response" | grep -q '"status":"ok"'; then
        print_success "Search test passed"
        
        if [ "$JQ_AVAILABLE" = true ]; then
            local result_count
            result_count=$(echo "$search_response" | jq '.result | length')
            print_status "Found $result_count similar vectors:"
            echo "$search_response" | jq -r '.result[] | "  ID: \(.id), Score: \(.score), Text: \(.payload.text)"'
        fi
    else
        print_error "Search test failed: $search_response"
        return 1
    fi
}

# Test filtering
test_filtering() {
    print_status "Testing filtering functionality..."
    
    # Generate a query vector
    local query_vector="["
    for ((k=0; k<VECTOR_SIZE; k++)); do
        if [ $k -gt 0 ]; then
            query_vector="$query_vector,"
        fi
        local value=$(echo "scale=6; (1 + $k) * 0.001" | bc -l 2>/dev/null || echo "0.001")
        query_vector="$query_vector$value"
    done
    query_vector="$query_vector]"
    
    # Search with filter
    local filtered_search_response
    filtered_search_response=$(curl -s -X POST "http://$QDRANT_HOST:$QDRANT_PORT/collections/$TEST_COLLECTION/points/search" \
        -H "Content-Type: application/json" \
        -d "{
            \"vector\": $query_vector,
            \"limit\": 10,
            \"filter\": {
                \"must\": [
                    {
                        \"key\": \"batch\",
                        \"match\": {
                            \"value\": 1
                        }
                    }
                ]
            },
            \"with_payload\": true
        }")
    
    if echo "$filtered_search_response" | grep -q '"status":"ok"'; then
        print_success "Filtering test passed"
        
        if [ "$JQ_AVAILABLE" = true ]; then
            local filtered_count
            filtered_count=$(echo "$filtered_search_response" | jq '.result | length')
            print_status "Found $filtered_count vectors in batch 1"
        fi
    else
        print_error "Filtering test failed: $filtered_search_response"
        return 1
    fi
}

# Performance benchmark
run_performance_benchmark() {
    print_status "Running performance benchmark..."
    
    # Create benchmark collection
    print_status "Creating benchmark collection '$BENCHMARK_COLLECTION'..."
    curl -s -X DELETE "http://$QDRANT_HOST:$QDRANT_PORT/collections/$BENCHMARK_COLLECTION" >/dev/null 2>&1 || true
    
    local create_response
    create_response=$(curl -s -X PUT "http://$QDRANT_HOST:$QDRANT_PORT/collections/$BENCHMARK_COLLECTION" \
        -H "Content-Type: application/json" \
        -d "{
            \"vectors\": {
                \"size\": $VECTOR_SIZE,
                \"distance\": \"Cosine\"
            },
            \"optimizers_config\": {
                \"default_segment_number\": 4
            }
        }")
    
    if ! echo "$create_response" | grep -q '"status":"ok"'; then
        print_error "Failed to create benchmark collection"
        return 1
    fi
    
    # Benchmark insertion
    print_status "Benchmarking vector insertion..."
    local num_benchmark_vectors=1000
    local start_time=$(date +%s.%N)
    
    # Insert vectors in larger batches for better performance
    local batch_size=50
    for ((i=1; i<=num_benchmark_vectors; i+=batch_size)); do
        local batch_end=$((i + batch_size - 1))
        if [ $batch_end -gt $num_benchmark_vectors ]; then
            batch_end=$num_benchmark_vectors
        fi
        
        # Generate batch
        local points_json="["
        for ((j=i; j<=batch_end; j++)); do
            if [ $j -gt $i ]; then
                points_json="$points_json,"
            fi
            
            local vector="["
            for ((k=0; k<VECTOR_SIZE; k++)); do
                if [ $k -gt 0 ]; then
                    vector="$vector,"
                fi
                local value=$(echo "scale=6; s($j + $k)" | bc -l 2>/dev/null || echo "0.5")
                vector="$vector$value"
            done
            vector="$vector]"
            
            points_json="$points_json{
                \"id\": $j,
                \"vector\": $vector,
                \"payload\": {\"id\": $j}
            }"
        done
        points_json="$points_json]"
        
        curl -s -X PUT "http://$QDRANT_HOST:$QDRANT_PORT/collections/$BENCHMARK_COLLECTION/points" \
            -H "Content-Type: application/json" \
            -d "{\"points\": $points_json}" >/dev/null
        
        if [ $((i % 200)) -eq 1 ]; then
            print_status "Inserted $((i + batch_size - 1))/$num_benchmark_vectors vectors..."
        fi
    done
    
    local insert_end_time=$(date +%s.%N)
    local insert_duration=$(echo "$insert_end_time - $start_time" | bc -l)
    local vectors_per_second=$(echo "scale=2; $num_benchmark_vectors / $insert_duration" | bc -l)
    
    print_success "Insertion benchmark complete:"
    echo "  - Vectors: $num_benchmark_vectors"
    echo "  - Duration: ${insert_duration}s"
    echo "  - Rate: ${vectors_per_second} vectors/second"
    
    # Wait for indexing
    sleep 5
    
    # Benchmark search
    print_status "Benchmarking search performance..."
    local num_search_queries=100
    local search_start_time=$(date +%s.%N)
    
    for ((i=1; i<=num_search_queries; i++)); do
        local query_vector="["
        for ((k=0; k<VECTOR_SIZE; k++)); do
            if [ $k -gt 0 ]; then
                query_vector="$query_vector,"
            fi
            local value=$(echo "scale=6; s($i + $k)" | bc -l 2>/dev/null || echo "0.5")
            query_vector="$query_vector$value"
        done
        query_vector="$query_vector]"
        
        curl -s -X POST "http://$QDRANT_HOST:$QDRANT_PORT/collections/$BENCHMARK_COLLECTION/points/search" \
            -H "Content-Type: application/json" \
            -d "{
                \"vector\": $query_vector,
                \"limit\": 10
            }" >/dev/null
    done
    
    local search_end_time=$(date +%s.%N)
    local search_duration=$(echo "$search_end_time - $search_start_time" | bc -l)
    local queries_per_second=$(echo "scale=2; $num_search_queries / $search_duration" | bc -l)
    local avg_query_time=$(echo "scale=4; $search_duration / $num_search_queries * 1000" | bc -l)
    
    print_success "Search benchmark complete:"
    echo "  - Queries: $num_search_queries"
    echo "  - Duration: ${search_duration}s"
    echo "  - Rate: ${queries_per_second} queries/second"
    echo "  - Average query time: ${avg_query_time}ms"
}

# Resource usage check
check_resource_usage() {
    print_status "Checking resource usage..."
    
    if command_exists kubectl; then
        print_status "Pod resource usage:"
        kubectl top pods -n "$NAMESPACE" 2>/dev/null || print_warning "Metrics not available yet"
        
        print_status "Node resource usage:"
        kubectl top nodes 2>/dev/null || print_warning "Node metrics not available yet"
        
        print_status "Pod details:"
        kubectl get pods -n "$NAMESPACE" -o wide
    fi
}

# Cleanup test data
cleanup_test_data() {
    print_status "Cleaning up test data..."
    
    # Delete test collections
    curl -s -X DELETE "http://$QDRANT_HOST:$QDRANT_PORT/collections/$TEST_COLLECTION" >/dev/null 2>&1 || true
    curl -s -X DELETE "http://$QDRANT_HOST:$QDRANT_PORT/collections/$BENCHMARK_COLLECTION" >/dev/null 2>&1 || true
    
    print_success "Test data cleaned up"
}

# Display final summary
display_summary() {
    print_success "OrianeVectorDB testing complete!"
    echo
    echo "Test Summary:"
    echo "============="
    echo "✓ Health checks passed"
    echo "✓ Test collection created and populated"
    echo "✓ Vector search functionality verified"
    echo "✓ Filtering functionality verified"
    echo "✓ Performance benchmarks completed"
    echo "✓ Resource usage checked"
    echo "✓ Test data cleaned up"
    echo
    print_status "OrianeVectorDB is ready for development!"
    echo
    echo "Access Information:"
    echo "- HTTP API: http://$QDRANT_HOST:$QDRANT_PORT"
    echo "- gRPC API: $QDRANT_HOST:$QDRANT_GRPC_PORT"
    echo "- Web UI: http://$QDRANT_HOST:$QDRANT_PORT/dashboard"
    echo
    echo "Useful endpoints:"
    echo "- Health: curl http://$QDRANT_HOST:$QDRANT_PORT/health"
    echo "- Collections: curl http://$QDRANT_HOST:$QDRANT_PORT/collections"
    echo "- Cluster info: curl http://$QDRANT_HOST:$QDRANT_PORT/cluster"
}

# Main execution
main() {
    echo "================================"
    echo "OrianeVectorDB Test Suite"
    echo "================================"
    echo
    
    check_prerequisites
    check_connectivity
    perform_health_checks
    list_collections
    create_test_collection
    insert_test_vectors
    test_search
    test_filtering
    run_performance_benchmark
    check_resource_usage
    cleanup_test_data
    display_summary
}

# Handle script interruption
trap 'print_error "Script interrupted"; cleanup_test_data; exit 1' INT TERM

# Run main function
main "$@"
