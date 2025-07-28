#!/usr/bin/env python3
"""
Qdrant Vector Database Load Testing Suite

This script provides comprehensive performance testing for Qdrant vector databases:
- Simulates up to 1M vector searches
- Concurrent write operations testing
- Latency percentile measurements
- Performance regression analysis
- Customizable vector sizes and configurations

Usage:
    python3 loadtest.py --target-url http://localhost:6333 --test-type search --iterations 1000000
    python3 loadtest.py --config loadtest-config.json
    python3 loadtest.py --benchmark --vector-sizes 128,512,1536
"""

import argparse
import asyncio
import json
import logging
import os
import random
import statistics
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timedelta
from pathlib import Path
from typing import Dict, List, Optional, Tuple, Any, Callable
from dataclasses import dataclass, asdict
from threading import Lock

import numpy as np
import requests
from qdrant_client import QdrantClient, models
from qdrant_client.http.exceptions import ResponseHandlingException
from dotenv import load_dotenv
from tqdm import tqdm
from tenacity import retry, stop_after_attempt, wait_exponential

# Load environment variables
load_dotenv(".env.k8s")

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s',
    handlers=[
        logging.StreamHandler(sys.stdout),
        logging.FileHandler(f'loadtest-{datetime.now().strftime("%Y%m%d-%H%M%S")}.log')
    ]
)
logger = logging.getLogger(__name__)

@dataclass
class LoadTestConfig:
    """Configuration for load testing"""
    target_url: str
    api_key: Optional[str] = None
    iterations: int = 100000
    concurrent_workers: int = 10
    vector_size: int = 512
    collection_name: str = "loadtest_collection"
    test_type: str = "search"  # search, write, mixed
    batch_size: int = 100
    timeout: int = 30
    percentiles: List[float] = None
    warmup_iterations: int = 1000
    
    def __post_init__(self):
        if self.percentiles is None:
            self.percentiles = [50.0, 90.0, 95.0, 99.0, 99.9]

@dataclass
class PerformanceMetrics:
    """Performance metrics collection"""
    total_operations: int = 0
    successful_operations: int = 0
    failed_operations: int = 0
    total_time: float = 0.0
    latencies: List[float] = None
    errors: List[str] = None
    throughput: float = 0.0
    percentiles: Dict[float, float] = None
    
    def __post_init__(self):
        if self.latencies is None:
            self.latencies = []
        if self.errors is None:
            self.errors = []
        if self.percentiles is None:
            self.percentiles = {}

class LoadTestError(Exception):
    """Custom exception for load testing errors"""
    pass

class QdrantLoadTester:
    """Comprehensive Qdrant load testing framework"""
    
    def __init__(self, config: LoadTestConfig):
        self.config = config
        self.client = None
        self.metrics = PerformanceMetrics()
        self.results_lock = Lock()
        self.test_vectors = []
        self.test_payloads = []
        
        # Initialize client
        self._initialize_client()
        
        # Generate test data
        self._generate_test_data()
    
    def _initialize_client(self):
        """Initialize Qdrant client with retry logic"""
        try:
            self.client = QdrantClient(
                url=self.config.target_url,
                api_key=self.config.api_key,
                timeout=self.config.timeout
            )
            
            # Test connection
            self.client.get_collections()
            logger.info(f"✅ Connected to Qdrant at {self.config.target_url}")
            
        except Exception as e:
            raise LoadTestError(f"Failed to initialize Qdrant client: {e}")
    
    def _generate_test_data(self):
        """Generate test vectors and payloads"""
        logger.info(f"Generating test data (vector size: {self.config.vector_size})...")
        
        # Generate random vectors
        for i in range(self.config.iterations + self.config.warmup_iterations):
            vector = np.random.rand(self.config.vector_size).astype(np.float32).tolist()
            self.test_vectors.append(vector)
            
            # Generate test payload
            payload = {
                "id": f"test_vector_{i}",
                "timestamp": datetime.now().isoformat(),
                "category": random.choice(["image", "text", "audio", "video"]),
                "user_id": f"user_{random.randint(1, 1000)}",
                "metadata": {
                    "size": len(vector),
                    "test_run": True,
                    "batch": i // self.config.batch_size
                }
            }
            self.test_payloads.append(payload)
        
        logger.info(f"✅ Generated {len(self.test_vectors)} test vectors")
    
    @retry(stop=stop_after_attempt(3), wait=wait_exponential(multiplier=1, min=4, max=10))
    def _setup_test_collection(self):
        """Setup test collection with proper configuration"""
        logger.info(f"Setting up test collection: {self.config.collection_name}")
        
        try:
            # Delete existing collection if it exists
            try:
                self.client.delete_collection(self.config.collection_name)
                logger.info(f"Deleted existing collection: {self.config.collection_name}")
            except:
                pass  # Collection doesn't exist
            
            # Create new collection
            self.client.create_collection(
                collection_name=self.config.collection_name,
                vectors_config=models.VectorParams(
                    size=self.config.vector_size,
                    distance=models.Distance.COSINE
                ),
                optimizers_config=models.OptimizersConfig(
                    default_segment_number=2,
                    max_segment_size=20000,
                    memmap_threshold=20000,
                    indexing_threshold=20000,
                    flush_interval_sec=5,
                    max_optimization_threads=1
                ),
                hnsw_config=models.HnswConfig(
                    m=16,
                    ef_construct=100,
                    full_scan_threshold=10000,
                    max_indexing_threads=0,
                    on_disk=False
                )
            )
            
            logger.info(f"✅ Created test collection: {self.config.collection_name}")
            
            # Create indexes for better performance
            self.client.create_payload_index(
                collection_name=self.config.collection_name,
                field_name="category",
                field_schema=models.PayloadSchemaType.KEYWORD
            )
            
            self.client.create_payload_index(
                collection_name=self.config.collection_name,
                field_name="user_id", 
                field_schema=models.PayloadSchemaType.KEYWORD
            )
            
        except Exception as e:
            raise LoadTestError(f"Failed to setup test collection: {e}")
    
    def _populate_collection(self, num_vectors: int = 10000):
        """Populate collection with initial test data"""
        logger.info(f"Populating collection with {num_vectors} initial vectors...")
        
        points = []
        for i in range(num_vectors):
            points.append(
                models.PointStruct(
                    id=i,
                    vector=self.test_vectors[i],
                    payload=self.test_payloads[i]
                )
            )
        
        # Insert in batches
        batch_size = self.config.batch_size
        for i in range(0, len(points), batch_size):
            batch = points[i:i + batch_size]
            self.client.upsert(
                collection_name=self.config.collection_name,
                points=batch,
                wait=True
            )
        
        logger.info(f"✅ Populated collection with {num_vectors} vectors")
    
    def _measure_latency(self, operation: Callable) -> Tuple[float, Any, Optional[str]]:
        """Measure operation latency and capture results/errors"""
        start_time = time.perf_counter()
        error = None
        result = None
        
        try:
            result = operation()
        except Exception as e:
            error = str(e)
        
        end_time = time.perf_counter()
        latency = (end_time - start_time) * 1000  # Convert to milliseconds
        
        return latency, result, error
    
    def _perform_search_operation(self, vector_idx: int) -> Dict:
        """Perform a single search operation"""
        def search_op():
            return self.client.search(
                collection_name=self.config.collection_name,
                query_vector=self.test_vectors[vector_idx],
                limit=10,
                with_payload=True,
                with_vectors=False
            )
        
        latency, result, error = self._measure_latency(search_op)
        
        with self.results_lock:
            self.metrics.total_operations += 1
            self.metrics.latencies.append(latency)
            
            if error:
                self.metrics.failed_operations += 1
                self.metrics.errors.append(error)
            else:
                self.metrics.successful_operations += 1
        
        return {
            'latency': latency,
            'error': error,
            'results_count': len(result) if result else 0
        }
    
    def _perform_write_operation(self, vector_idx: int) -> Dict:
        """Perform a single write operation"""
        def write_op():
            point = models.PointStruct(
                id=vector_idx + 100000,  # Offset to avoid conflicts
                vector=self.test_vectors[vector_idx],
                payload=self.test_payloads[vector_idx]
            )
            return self.client.upsert(
                collection_name=self.config.collection_name,
                points=[point],
                wait=True
            )
        
        latency, result, error = self._measure_latency(write_op)
        
        with self.results_lock:
            self.metrics.total_operations += 1
            self.metrics.latencies.append(latency)
            
            if error:
                self.metrics.failed_operations += 1
                self.metrics.errors.append(error)
            else:
                self.metrics.successful_operations += 1
        
        return {
            'latency': latency,
            'error': error,
            'success': error is None
        }
    
    def _perform_mixed_operation(self, vector_idx: int) -> Dict:
        """Perform mixed read/write operations"""
        # 80% search, 20% write operations
        if random.random() < 0.8:
            return self._perform_search_operation(vector_idx)
        else:
            return self._perform_write_operation(vector_idx)
    
    def _warmup(self):
        """Perform warmup operations to stabilize performance"""
        logger.info(f"Performing warmup with {self.config.warmup_iterations} operations...")
        
        warmup_start = time.perf_counter()
        
        with ThreadPoolExecutor(max_workers=min(5, self.config.concurrent_workers)) as executor:
            futures = []
            
            for i in range(self.config.warmup_iterations):
                vector_idx = i % len(self.test_vectors)
                future = executor.submit(self._perform_search_operation, vector_idx)
                futures.append(future)
            
            # Wait for all warmup operations to complete
            for future in as_completed(futures):
                try:
                    future.result()
                except Exception as e:
                    logger.warning(f"Warmup operation failed: {e}")
        
        warmup_time = time.perf_counter() - warmup_start
        logger.info(f"✅ Warmup completed in {warmup_time:.2f} seconds")
        
        # Reset metrics after warmup
        with self.results_lock:
            self.metrics = PerformanceMetrics()
    
    def run_load_test(self) -> PerformanceMetrics:
        """Run the main load test"""
        logger.info(f"Starting load test: {self.config.test_type} operations")
        logger.info(f"Configuration: {self.config.iterations} iterations, {self.config.concurrent_workers} workers")
        
        # Setup
        self._setup_test_collection()
        
        if self.config.test_type in ['search', 'mixed']:
            self._populate_collection()
        
        # Warmup
        self._warmup()
        
        # Select operation type
        operation_map = {
            'search': self._perform_search_operation,
            'write': self._perform_write_operation,
            'mixed': self._perform_mixed_operation
        }
        
        operation_func = operation_map.get(self.config.test_type)
        if not operation_func:
            raise LoadTestError(f"Unknown test type: {self.config.test_type}")
        
        # Main test execution
        start_time = time.perf_counter()
        
        with ThreadPoolExecutor(max_workers=self.config.concurrent_workers) as executor:
            futures = []
            
            # Submit all operations
            with tqdm(total=self.config.iterations, desc="Submitting operations") as pbar:
                for i in range(self.config.iterations):
                    vector_idx = (i + self.config.warmup_iterations) % len(self.test_vectors)
                    future = executor.submit(operation_func, vector_idx)
                    futures.append(future)
                    pbar.update(1)
            
            # Collect results
            completed = 0
            with tqdm(total=self.config.iterations, desc="Processing results") as pbar:
                for future in as_completed(futures):
                    try:
                        result = future.result()
                        completed += 1
                        pbar.update(1)
                        
                        # Log progress periodically
                        if completed % (self.config.iterations // 10) == 0:
                            logger.info(f"Completed {completed}/{self.config.iterations} operations")
                            
                    except Exception as e:
                        logger.error(f"Operation failed: {e}")
                        with self.results_lock:
                            self.metrics.failed_operations += 1
                            self.metrics.errors.append(str(e))
        
        end_time = time.perf_counter()
        total_time = end_time - start_time
        
        # Calculate final metrics
        with self.results_lock:
            self.metrics.total_time = total_time
            self.metrics.throughput = self.metrics.successful_operations / total_time if total_time > 0 else 0
            
            # Calculate percentiles
            if self.metrics.latencies:
                for percentile in self.config.percentiles:
                    self.metrics.percentiles[percentile] = np.percentile(self.metrics.latencies, percentile)
        
        logger.info(f"✅ Load test completed in {total_time:.2f} seconds")
        return self.metrics
    
    def run_benchmark_suite(self, vector_sizes: List[int]) -> Dict[int, PerformanceMetrics]:
        """Run benchmark tests across different vector sizes"""
        logger.info(f"Running benchmark suite for vector sizes: {vector_sizes}")
        
        results = {}
        original_vector_size = self.config.vector_size
        original_iterations = self.config.iterations
        
        # Use smaller iteration count for benchmarks
        self.config.iterations = min(10000, self.config.iterations)
        
        try:
            for vector_size in vector_sizes:
                logger.info(f"Running benchmark for vector size: {vector_size}")
                
                # Update configuration
                self.config.vector_size = vector_size
                self.config.collection_name = f"benchmark_{vector_size}d"
                
                # Regenerate test data for new vector size
                self._generate_test_data()
                
                # Run test
                metrics = self.run_load_test()
                results[vector_size] = metrics
                
                logger.info(f"Completed benchmark for {vector_size}d vectors")
                
        finally:
            # Restore original configuration
            self.config.vector_size = original_vector_size
            self.config.iterations = original_iterations
        
        return results
    
    def cleanup(self):
        """Cleanup test resources"""
        try:
            if self.client and self.config.collection_name:
                self.client.delete_collection(self.config.collection_name)
                logger.info(f"Cleaned up test collection: {self.config.collection_name}")
        except Exception as e:
            logger.warning(f"Failed to cleanup: {e}")
    
    def generate_report(self, metrics: PerformanceMetrics, output_file: Optional[str] = None) -> Dict:
        """Generate comprehensive performance report"""
        report = {
            "test_configuration": asdict(self.config),
            "timestamp": datetime.now().isoformat(),
            "performance_metrics": {
                "total_operations": metrics.total_operations,
                "successful_operations": metrics.successful_operations,
                "failed_operations": metrics.failed_operations,
                "success_rate": (metrics.successful_operations / metrics.total_operations * 100) if metrics.total_operations > 0 else 0,
                "total_time_seconds": metrics.total_time,
                "throughput_ops_per_second": metrics.throughput,
                "average_latency_ms": statistics.mean(metrics.latencies) if metrics.latencies else 0,
                "median_latency_ms": statistics.median(metrics.latencies) if metrics.latencies else 0,
                "min_latency_ms": min(metrics.latencies) if metrics.latencies else 0,
                "max_latency_ms": max(metrics.latencies) if metrics.latencies else 0,
                "latency_percentiles": metrics.percentiles,
                "latency_std_dev": statistics.stdev(metrics.latencies) if len(metrics.latencies) > 1 else 0
            },
            "error_analysis": {
                "error_count": len(metrics.errors),
                "error_rate": (len(metrics.errors) / metrics.total_operations * 100) if metrics.total_operations > 0 else 0,
                "unique_errors": list(set(metrics.errors)) if metrics.errors else []
            }
        }
        
        if output_file:
            with open(output_file, 'w') as f:
                json.dump(report, f, indent=2)
            logger.info(f"Report saved to: {output_file}")
        
        return report
    
    def print_summary(self, metrics: PerformanceMetrics):
        """Print test summary to console"""
        print("\n" + "="*80)
        print("QDRANT LOAD TEST SUMMARY")
        print("="*80)
        print(f"Test Type: {self.config.test_type}")
        print(f"Target URL: {self.config.target_url}")
        print(f"Vector Size: {self.config.vector_size}")
        print(f"Collection: {self.config.collection_name}")
        print(f"Concurrent Workers: {self.config.concurrent_workers}")
        print("-"*80)
        print(f"Total Operations: {metrics.total_operations:,}")
        print(f"Successful Operations: {metrics.successful_operations:,}")
        print(f"Failed Operations: {metrics.failed_operations:,}")
        print(f"Success Rate: {(metrics.successful_operations / metrics.total_operations * 100):.2f}%" if metrics.total_operations > 0 else "N/A")
        print(f"Total Time: {metrics.total_time:.2f} seconds")
        print(f"Throughput: {metrics.throughput:.2f} ops/sec")
        print("-"*80)
        
        if metrics.latencies:
            print("LATENCY STATISTICS (milliseconds):")
            print(f"  Average: {statistics.mean(metrics.latencies):.2f} ms")
            print(f"  Median: {statistics.median(metrics.latencies):.2f} ms")
            print(f"  Min: {min(metrics.latencies):.2f} ms")
            print(f"  Max: {max(metrics.latencies):.2f} ms")
            print(f"  Std Dev: {statistics.stdev(metrics.latencies):.2f} ms" if len(metrics.latencies) > 1 else "  Std Dev: N/A")
            print("  Percentiles:")
            
            for percentile, value in sorted(metrics.percentiles.items()):
                print(f"    P{percentile}: {value:.2f} ms")
        
        if metrics.errors:
            print("-"*80)
            print("ERROR ANALYSIS:")
            print(f"  Error Count: {len(metrics.errors)}")
            print(f"  Error Rate: {(len(metrics.errors) / metrics.total_operations * 100):.2f}%" if metrics.total_operations > 0 else "N/A")
            print("  Unique Errors:")
            for error in set(metrics.errors):
                count = metrics.errors.count(error)
                print(f"    {error} (x{count})")
        
        print("="*80)

def load_config_file(config_path: str) -> LoadTestConfig:
    """Load configuration from JSON file"""
    try:
        with open(config_path, 'r') as f:
            config_data = json.load(f)
        
        return LoadTestConfig(**config_data)
    except Exception as e:
        raise LoadTestError(f"Failed to load configuration file: {e}")

def main():
    parser = argparse.ArgumentParser(description="Qdrant Load Testing Suite")
    parser.add_argument("--target-url", help="Target Qdrant URL (e.g., http://localhost:6333)")
    parser.add_argument("--api-key", help="Qdrant API key")
    parser.add_argument("--config", help="Path to configuration JSON file")
    parser.add_argument("--test-type", choices=['search', 'write', 'mixed'], default='search', help="Type of test to run")
    parser.add_argument("--iterations", type=int, default=100000, help="Number of operations to perform")
    parser.add_argument("--concurrent-workers", type=int, default=10, help="Number of concurrent workers")
    parser.add_argument("--vector-size", type=int, default=512, help="Vector dimension size")
    parser.add_argument("--collection-name", default="loadtest_collection", help="Test collection name")
    parser.add_argument("--batch-size", type=int, default=100, help="Batch size for operations")
    parser.add_argument("--timeout", type=int, default=30, help="Request timeout in seconds")
    parser.add_argument("--warmup-iterations", type=int, default=1000, help="Number of warmup operations")
    parser.add_argument("--benchmark", action="store_true", help="Run benchmark suite")
    parser.add_argument("--vector-sizes", help="Comma-separated list of vector sizes for benchmarking (e.g., 128,512,1536)")
    parser.add_argument("--output-report", help="Output file for detailed JSON report")
    parser.add_argument("--cleanup", action="store_true", help="Cleanup test collections after completion")
    
    args = parser.parse_args()
    
    try:
        # Load configuration
        if args.config:
            config = load_config_file(args.config)
        else:
            # Use environment variables as fallback
            target_url = args.target_url or os.getenv("QDRANT_URL", "http://localhost:6333")
            api_key = args.api_key or os.getenv("QDRANT_KEY")
            
            if not target_url:
                logger.error("Target URL must be provided via --target-url or QDRANT_URL environment variable")
                sys.exit(1)
            
            config = LoadTestConfig(
                target_url=target_url,
                api_key=api_key,
                iterations=args.iterations,
                concurrent_workers=args.concurrent_workers,
                vector_size=args.vector_size,
                collection_name=args.collection_name,
                test_type=args.test_type,
                batch_size=args.batch_size,
                timeout=args.timeout,
                warmup_iterations=args.warmup_iterations
            )
        
        logger.info(f"Starting load test with configuration: {config}")
        
        # Initialize load tester
        tester = QdrantLoadTester(config)
        
        try:
            if args.benchmark:
                # Run benchmark suite
                if args.vector_sizes:
                    vector_sizes = [int(size.strip()) for size in args.vector_sizes.split(',')]
                else:
                    vector_sizes = [128, 256, 512, 768, 1024, 1536]
                
                logger.info(f"Running benchmark suite for vector sizes: {vector_sizes}")
                benchmark_results = tester.run_benchmark_suite(vector_sizes)
                
                # Print benchmark summary
                print("\n" + "="*80)
                print("BENCHMARK SUITE RESULTS")
                print("="*80)
                
                for vector_size, metrics in benchmark_results.items():
                    print(f"\nVector Size: {vector_size}d")
                    print(f"  Throughput: {metrics.throughput:.2f} ops/sec")
                    print(f"  Avg Latency: {statistics.mean(metrics.latencies):.2f} ms" if metrics.latencies else "  Avg Latency: N/A")
                    print(f"  P95 Latency: {metrics.percentiles.get(95.0, 'N/A'):.2f} ms" if metrics.percentiles.get(95.0) else "  P95 Latency: N/A")
                    print(f"  P99 Latency: {metrics.percentiles.get(99.0, 'N/A'):.2f} ms" if metrics.percentiles.get(99.0) else "  P99 Latency: N/A")
                    print(f"  Success Rate: {(metrics.successful_operations / metrics.total_operations * 100):.2f}%" if metrics.total_operations > 0 else "  Success Rate: N/A")
                
                # Save benchmark report
                if args.output_report:
                    benchmark_report = {
                        "benchmark_suite": True,
                        "timestamp": datetime.now().isoformat(),
                        "results": {}
                    }
                    
                    for vector_size, metrics in benchmark_results.items():
                        benchmark_report["results"][str(vector_size)] = tester.generate_report(metrics)
                    
                    with open(args.output_report, 'w') as f:
                        json.dump(benchmark_report, f, indent=2)
                    
                    logger.info(f"Benchmark report saved to: {args.output_report}")
                
            else:
                # Run single test
                metrics = tester.run_load_test()
                
                # Print summary
                tester.print_summary(metrics)
                
                # Generate report
                if args.output_report:
                    tester.generate_report(metrics, args.output_report)
            
        finally:
            # Cleanup if requested
            if args.cleanup:
                tester.cleanup()
        
        logger.info("🎉 Load testing completed successfully!")
        
    except KeyboardInterrupt:
        logger.info("Load test interrupted by user")
        sys.exit(1)
    except LoadTestError as e:
        logger.error(f"Load test error: {e}")
        sys.exit(1)
    except Exception as e:
        logger.error(f"Unexpected error: {e}")
        sys.exit(1)

if __name__ == "__main__":
    main()
