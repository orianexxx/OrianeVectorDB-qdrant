# Qdrant Performance Testing Suite

This directory contains a comprehensive performance testing suite for Qdrant vector database deployments. The suite provides load testing, benchmarking, and automated regression testing capabilities.

## Components

### Core Scripts

- **`loadtest.py`** - Main load testing framework with support for 1M+ vector searches, concurrent operations, and detailed performance metrics
- **`performance-regression.py`** - Automated regression testing with baseline comparison and CI/CD integration
- **`run-performance-tests.sh`** - Automated test runner for CI/CD pipelines

### Configuration Files

- **`configs/benchmark-small-vectors.json`** - Configuration for 128-dimensional vectors
- **`configs/benchmark-medium-vectors.json`** - Configuration for 512-dimensional vectors  
- **`configs/benchmark-large-vectors.json`** - Configuration for 1536-dimensional vectors
- **`configs/benchmark-mixed-workload.json`** - Mixed read/write workload configuration
- **`configs/regression-thresholds.json`** - Configurable regression detection thresholds

## Features

### Load Testing (`loadtest.py`)

- **Vector Search Testing**: Simulate up to 1M vector searches with configurable concurrency
- **Write Operations**: Test concurrent vector insertions and updates
- **Mixed Workloads**: Combine search and write operations (80/20 split by default)
- **Multiple Vector Sizes**: Support for any vector dimension (128d to 1536d+)
- **Performance Metrics**: 
  - Throughput (operations per second)
  - Latency percentiles (P50, P90, P95, P99, P99.9)
  - Error rates and failure analysis
  - Statistical analysis with standard deviations
- **Warmup Periods**: Configurable warmup to stabilize performance
- **Progress Tracking**: Real-time progress bars and logging
- **Resource Cleanup**: Automatic test collection cleanup

### Regression Testing (`performance-regression.py`)

- **Baseline Management**: Create and store performance baselines
- **Automated Comparison**: Compare current performance against baselines
- **Configurable Thresholds**: Set custom regression detection levels
- **Severity Classification**: Minor, Moderate, Major, and Critical regression levels
- **CI/CD Integration**: Exit codes and JSON reports for automation
- **Historical Tracking**: Maintain history of performance results
- **Automated Cleanup**: Remove old test results

### Benchmark Suite

- **Multi-Vector Benchmarking**: Test across multiple vector dimensions simultaneously
- **Comparative Analysis**: Side-by-side performance comparison
- **Automated Reporting**: JSON and console output formats
- **Performance Targets**: Compare against expected performance baselines

## Installation

1. **Install Dependencies**:
   ```bash
   cd k8s/scripts
   pip install -r requirements.txt
   ```

2. **Set Environment Variables**:
   ```bash
   export QDRANT_URL="http://your-qdrant-instance:6333"
   export QDRANT_KEY="your-api-key-if-required"
   ```

## Usage Examples

### 1. Run Comprehensive Benchmark Suite

```bash
# Automated benchmark across all vector sizes
./run-performance-tests.sh --type benchmark

# Manual benchmark with custom parameters
python3 loadtest.py --benchmark --vector-sizes 128,512,1536 --iterations 100000
```

### 2. Single Load Test

```bash
# Using configuration file
python3 loadtest.py --config configs/benchmark-medium-vectors.json

# Manual configuration
python3 loadtest.py --target-url http://localhost:6333 \
                   --test-type search \
                   --iterations 1000000 \
                   --concurrent-workers 12 \
                   --vector-size 512
```

### 3. Create Performance Baseline

```bash
# Create baseline for future regression testing
python3 performance-regression.py --baseline \
                                 --config configs/benchmark-medium-vectors.json \
                                 --baseline-name "production-v1.0"
```

### 4. Run Regression Test

```bash
# Test against existing baseline
python3 performance-regression.py --test \
                                 --config configs/benchmark-medium-vectors.json \
                                 --baseline-file baselines/production-v1.0.json
```

### 5. CI/CD Integration

```bash
# Automated test with CI-friendly output
./run-performance-tests.sh --type regression \
                          --config configs/benchmark-medium-vectors.json \
                          --baseline baselines/production-v1.0.json
```

## Configuration

### Load Test Configuration

```json
{
  "target_url": "http://localhost:6333",
  "api_key": null,
  "iterations": 100000,
  "concurrent_workers": 10,
  "vector_size": 512,
  "collection_name": "loadtest_collection",
  "test_type": "search",
  "batch_size": 100,
  "timeout": 30,
  "percentiles": [50.0, 90.0, 95.0, 99.0, 99.9],
  "warmup_iterations": 2000
}
```

### Regression Thresholds

```json
{
  "throughput_degradation_minor": 5.0,
  "throughput_degradation_major": 20.0,
  "latency_increase_minor": 10.0,
  "latency_increase_major": 35.0,
  "error_rate_increase_minor": 1.0,
  "error_rate_increase_major": 5.0
}
```

## Performance Targets

### Expected Performance (Reference Hardware: 4 CPU, 8GB RAM)

| Vector Size | Throughput (ops/sec) | P95 Latency (ms) | P99 Latency (ms) |
|-------------|---------------------|------------------|------------------|
| 128d        | 2000+               | <10              | <25              |
| 512d        | 1500+               | <15              | <35              |
| 1536d       | 800+                | <25              | <50              |

## Test Types

### Search Tests
- Pure vector similarity search operations
- Configurable result limits and filters
- Payload retrieval testing

### Write Tests  
- Vector insertion operations
- Batch write performance
- Concurrent write scaling

### Mixed Workloads
- 80% search, 20% write operations
- Real-world usage simulation
- Resource contention testing

## Monitoring and Reporting

### Console Output
- Real-time progress tracking
- Detailed performance summaries
- Error analysis and reporting

### JSON Reports
```json
{
  "performance_metrics": {
    "throughput_ops_per_second": 1247.3,
    "average_latency_ms": 8.02,
    "p95_latency_ms": 15.4,
    "p99_latency_ms": 28.1,
    "success_rate": 99.98
  },
  "regression_analysis": {
    "regression_detected": false,
    "overall_severity": "none"
  }
}
```

## CI/CD Integration

### GitHub Actions Example

```yaml
name: Performance Tests
jobs:
  performance:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3
      - name: Setup Qdrant
        run: docker run -d -p 6333:6333 qdrant/qdrant
      - name: Run Performance Tests
        run: |
          cd k8s/scripts
          ./run-performance-tests.sh --type regression \
                                    --config configs/benchmark-medium-vectors.json \
                                    --baseline-file baselines/main-branch.json
```

### Jenkins Pipeline

```groovy
pipeline {
    agent any
    stages {
        stage('Performance Tests') {
            steps {
                sh '''
                    cd k8s/scripts
                    ./run-performance-tests.sh --type benchmark
                '''
            }
            post {
                always {
                    archiveArtifacts artifacts: 'k8s/scripts/reports/*.json'
                }
            }
        }
    }
}
```

## Troubleshooting

### Common Issues

1. **Connection Errors**
   - Verify Qdrant URL and API key
   - Check network connectivity
   - Ensure Qdrant is running and accessible

2. **Memory Issues**
   - Reduce concurrent workers for large vector sizes
   - Decrease batch sizes
   - Monitor system resources

3. **Timeout Errors**
   - Increase timeout values in configuration
   - Check Qdrant server performance
   - Reduce load intensity

### Performance Tuning

1. **For Higher Throughput**
   - Increase concurrent workers
   - Use larger batch sizes
   - Optimize Qdrant configuration

2. **For Lower Latency**
   - Reduce concurrent workers
   - Enable HNSW indexing
   - Use faster storage

3. **For Large Scale Tests**
   - Use distributed testing
   - Monitor resource usage
   - Implement gradual load increase

## Advanced Usage

### Custom Test Scenarios

```python
# Create custom test configuration
config = LoadTestConfig(
    target_url="http://localhost:6333",
    iterations=1000000,
    concurrent_workers=20,
    vector_size=768,
    test_type="mixed",
    batch_size=200
)

# Run custom test
tester = QdrantLoadTester(config)
metrics = tester.run_load_test()
```

### Programmatic API

```python
# Create and analyze regression
regression_tester = PerformanceRegressionTester()
analysis = regression_tester.run_regression_test(config, baseline_file)

# Custom threshold evaluation
if analysis.overall_severity in [RegressionSeverity.MAJOR, RegressionSeverity.CRITICAL]:
    send_alert(analysis.summary)
```

## Contributing

When adding new test configurations or features:

1. Follow existing naming conventions
2. Add appropriate documentation
3. Include example configurations
4. Test with multiple vector sizes
5. Verify CI/CD integration

## License

This performance testing suite is part of the Oriane Vector Database project and follows the same license terms.

## Contributors

Alex Colls

---

For questions or issues with the performance testing suite, please check the main project documentation or create an issue in the repository.
