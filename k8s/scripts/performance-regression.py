#!/usr/bin/env python3
"""
Automated Performance Regression Testing Suite for Qdrant Vector Database

This script provides automated performance regression testing capabilities:
- Baseline performance measurement and storage
- Regression detection with configurable thresholds
- Historical performance tracking
- Automated alerting for significant performance degradations
- Integration with CI/CD pipelines

Usage:
    python3 performance-regression.py --baseline --config benchmark-medium-vectors.json
    python3 performance-regression.py --test --config benchmark-medium-vectors.json
    python3 performance-regression.py --compare --baseline-file baseline.json --current-file current.json
"""

import argparse
import json
import logging
import os
import sys
import time
from datetime import datetime, timedelta
from pathlib import Path
from typing import Dict, List, Optional, Tuple, Any
from dataclasses import dataclass, asdict
from enum import Enum

import statistics
import numpy as np
from dotenv import load_dotenv

# Import our load testing framework
from loadtest import QdrantLoadTester, LoadTestConfig, PerformanceMetrics, LoadTestError

# Load environment variables
load_dotenv(".env.k8s")

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s',
    handlers=[
        logging.StreamHandler(sys.stdout),
        logging.FileHandler(f'regression-test-{datetime.now().strftime("%Y%m%d-%H%M%S")}.log')
    ]
)
logger = logging.getLogger(__name__)

class RegressionSeverity(Enum):
    """Severity levels for performance regressions"""
    NONE = "none"
    MINOR = "minor"
    MODERATE = "moderate" 
    MAJOR = "major"
    CRITICAL = "critical"

@dataclass
class RegressionThresholds:
    """Thresholds for detecting performance regressions"""
    throughput_degradation_minor: float = 5.0  # % decrease
    throughput_degradation_moderate: float = 10.0
    throughput_degradation_major: float = 20.0
    throughput_degradation_critical: float = 30.0
    
    latency_increase_minor: float = 10.0  # % increase
    latency_increase_moderate: float = 20.0
    latency_increase_major: float = 35.0
    latency_increase_critical: float = 50.0
    
    error_rate_increase_minor: float = 1.0  # % increase
    error_rate_increase_moderate: float = 2.0
    error_rate_increase_major: float = 5.0
    error_rate_increase_critical: float = 10.0

@dataclass
class RegressionResult:
    """Result of regression analysis"""
    metric_name: str
    baseline_value: float
    current_value: float
    change_percentage: float
    severity: RegressionSeverity
    is_regression: bool
    description: str

@dataclass
class RegressionAnalysis:
    """Complete regression analysis results"""
    baseline_timestamp: str
    current_timestamp: str
    overall_severity: RegressionSeverity
    regression_detected: bool
    results: List[RegressionResult]
    summary: str

class PerformanceRegressionTester:
    """Automated performance regression testing framework"""
    
    def __init__(self, thresholds: Optional[RegressionThresholds] = None):
        self.thresholds = thresholds or RegressionThresholds()
        self.baseline_dir = Path("baselines")
        self.results_dir = Path("regression-results")
        
        # Create directories
        self.baseline_dir.mkdir(exist_ok=True)
        self.results_dir.mkdir(exist_ok=True)
    
    def create_baseline(self, config: LoadTestConfig, baseline_name: Optional[str] = None) -> Dict:
        """Create a new performance baseline"""
        logger.info(f"Creating performance baseline with config: {config.collection_name}")
        
        # Run load test
        tester = QdrantLoadTester(config)
        
        try:
            metrics = tester.run_load_test()
            
            # Create baseline record
            baseline = {
                "baseline_name": baseline_name or f"{config.collection_name}_{config.vector_size}d",
                "timestamp": datetime.now().isoformat(),
                "config": asdict(config),
                "metrics": {
                    "total_operations": metrics.total_operations,
                    "successful_operations": metrics.successful_operations,
                    "failed_operations": metrics.failed_operations,
                    "success_rate": (metrics.successful_operations / metrics.total_operations * 100) if metrics.total_operations > 0 else 0,
                    "total_time_seconds": metrics.total_time,
                    "throughput_ops_per_second": metrics.throughput,
                    "average_latency_ms": statistics.mean(metrics.latencies) if metrics.latencies else 0,
                    "median_latency_ms": statistics.median(metrics.latencies) if metrics.latencies else 0,
                    "p95_latency_ms": metrics.percentiles.get(95.0, 0),
                    "p99_latency_ms": metrics.percentiles.get(99.0, 0),
                    "p999_latency_ms": metrics.percentiles.get(99.9, 0),
                    "min_latency_ms": min(metrics.latencies) if metrics.latencies else 0,
                    "max_latency_ms": max(metrics.latencies) if metrics.latencies else 0,
                    "latency_std_dev": statistics.stdev(metrics.latencies) if len(metrics.latencies) > 1 else 0,
                    "error_count": len(metrics.errors),
                    "error_rate": (len(metrics.errors) / metrics.total_operations * 100) if metrics.total_operations > 0 else 0
                },
                "environment": {
                    "target_url": config.target_url,
                    "vector_size": config.vector_size,
                    "concurrent_workers": config.concurrent_workers,
                    "test_type": config.test_type
                }
            }
            
            # Save baseline
            baseline_file = self.baseline_dir / f"{baseline['baseline_name']}.json"
            with open(baseline_file, 'w') as f:
                json.dump(baseline, f, indent=2)
            
            logger.info(f"✅ Baseline saved to: {baseline_file}")
            logger.info(f"Baseline performance - Throughput: {baseline['metrics']['throughput_ops_per_second']:.2f} ops/sec, P95: {baseline['metrics']['p95_latency_ms']:.2f}ms")
            
            return baseline
            
        finally:
            tester.cleanup()
    
    def run_regression_test(self, config: LoadTestConfig, baseline_file: str) -> RegressionAnalysis:
        """Run regression test against baseline"""
        logger.info(f"Running regression test against baseline: {baseline_file}")
        
        # Load baseline
        try:
            with open(baseline_file, 'r') as f:
                baseline = json.load(f)
        except Exception as e:
            raise LoadTestError(f"Failed to load baseline file {baseline_file}: {e}")
        
        # Run current test
        tester = QdrantLoadTester(config)
        
        try:
            metrics = tester.run_load_test()
            
            # Create current results
            current = {
                "timestamp": datetime.now().isoformat(),
                "config": asdict(config),
                "metrics": {
                    "total_operations": metrics.total_operations,
                    "successful_operations": metrics.successful_operations,
                    "failed_operations": metrics.failed_operations,
                    "success_rate": (metrics.successful_operations / metrics.total_operations * 100) if metrics.total_operations > 0 else 0,
                    "total_time_seconds": metrics.total_time,
                    "throughput_ops_per_second": metrics.throughput,
                    "average_latency_ms": statistics.mean(metrics.latencies) if metrics.latencies else 0,
                    "median_latency_ms": statistics.median(metrics.latencies) if metrics.latencies else 0,
                    "p95_latency_ms": metrics.percentiles.get(95.0, 0),
                    "p99_latency_ms": metrics.percentiles.get(99.0, 0),
                    "p999_latency_ms": metrics.percentiles.get(99.9, 0),
                    "min_latency_ms": min(metrics.latencies) if metrics.latencies else 0,
                    "max_latency_ms": max(metrics.latencies) if metrics.latencies else 0,
                    "latency_std_dev": statistics.stdev(metrics.latencies) if len(metrics.latencies) > 1 else 0,
                    "error_count": len(metrics.errors),
                    "error_rate": (len(metrics.errors) / metrics.total_operations * 100) if metrics.total_operations > 0 else 0
                }
            }
            
            # Perform regression analysis
            analysis = self.analyze_regression(baseline, current)
            
            # Save results
            result_file = self.results_dir / f"regression_{datetime.now().strftime('%Y%m%d_%H%M%S')}.json"
            with open(result_file, 'w') as f:
                json.dump({
                    "baseline": baseline,
                    "current": current,
                    "analysis": asdict(analysis)
                }, f, indent=2)
            
            logger.info(f"Regression test results saved to: {result_file}")
            
            return analysis
            
        finally:
            tester.cleanup()
    
    def analyze_regression(self, baseline: Dict, current: Dict) -> RegressionAnalysis:
        """Analyze performance regression between baseline and current results"""
        logger.info("Analyzing performance regression...")
        
        results = []
        baseline_metrics = baseline["metrics"]
        current_metrics = current["metrics"]
        
        # Analyze throughput (higher is better)
        throughput_change = self._calculate_percentage_change(
            baseline_metrics["throughput_ops_per_second"],
            current_metrics["throughput_ops_per_second"]
        )
        throughput_severity = self._evaluate_throughput_regression(-throughput_change)  # Negative because decrease is bad
        
        results.append(RegressionResult(
            metric_name="throughput_ops_per_second",
            baseline_value=baseline_metrics["throughput_ops_per_second"],
            current_value=current_metrics["throughput_ops_per_second"],
            change_percentage=throughput_change,
            severity=throughput_severity,
            is_regression=throughput_severity != RegressionSeverity.NONE,
            description=f"Throughput changed by {throughput_change:+.2f}% ({current_metrics['throughput_ops_per_second']:.2f} vs {baseline_metrics['throughput_ops_per_second']:.2f} ops/sec)"
        ))
        
        # Analyze P95 latency (lower is better)
        p95_change = self._calculate_percentage_change(
            baseline_metrics["p95_latency_ms"],
            current_metrics["p95_latency_ms"]
        )
        p95_severity = self._evaluate_latency_regression(p95_change)
        
        results.append(RegressionResult(
            metric_name="p95_latency_ms",
            baseline_value=baseline_metrics["p95_latency_ms"],
            current_value=current_metrics["p95_latency_ms"],
            change_percentage=p95_change,
            severity=p95_severity,
            is_regression=p95_severity != RegressionSeverity.NONE,
            description=f"P95 latency changed by {p95_change:+.2f}% ({current_metrics['p95_latency_ms']:.2f} vs {baseline_metrics['p95_latency_ms']:.2f} ms)"
        ))
        
        # Analyze P99 latency (lower is better)
        p99_change = self._calculate_percentage_change(
            baseline_metrics["p99_latency_ms"],
            current_metrics["p99_latency_ms"]
        )
        p99_severity = self._evaluate_latency_regression(p99_change)
        
        results.append(RegressionResult(
            metric_name="p99_latency_ms",
            baseline_value=baseline_metrics["p99_latency_ms"],
            current_value=current_metrics["p99_latency_ms"],
            change_percentage=p99_change,
            severity=p99_severity,
            is_regression=p99_severity != RegressionSeverity.NONE,
            description=f"P99 latency changed by {p99_change:+.2f}% ({current_metrics['p99_latency_ms']:.2f} vs {baseline_metrics['p99_latency_ms']:.2f} ms)"
        ))
        
        # Analyze average latency (lower is better)
        avg_latency_change = self._calculate_percentage_change(
            baseline_metrics["average_latency_ms"],
            current_metrics["average_latency_ms"]
        )
        avg_latency_severity = self._evaluate_latency_regression(avg_latency_change)
        
        results.append(RegressionResult(
            metric_name="average_latency_ms",
            baseline_value=baseline_metrics["average_latency_ms"],
            current_value=current_metrics["average_latency_ms"],
            change_percentage=avg_latency_change,
            severity=avg_latency_severity,
            is_regression=avg_latency_severity != RegressionSeverity.NONE,
            description=f"Average latency changed by {avg_latency_change:+.2f}% ({current_metrics['average_latency_ms']:.2f} vs {baseline_metrics['average_latency_ms']:.2f} ms)"
        ))
        
        # Analyze error rate (lower is better)
        error_rate_change = self._calculate_percentage_change(
            baseline_metrics["error_rate"],
            current_metrics["error_rate"]
        )
        error_severity = self._evaluate_error_rate_regression(error_rate_change)
        
        results.append(RegressionResult(
            metric_name="error_rate",
            baseline_value=baseline_metrics["error_rate"],
            current_value=current_metrics["error_rate"],
            change_percentage=error_rate_change,
            severity=error_severity,
            is_regression=error_severity != RegressionSeverity.NONE,
            description=f"Error rate changed by {error_rate_change:+.2f}% ({current_metrics['error_rate']:.2f} vs {baseline_metrics['error_rate']:.2f}%)"
        ))
        
        # Determine overall severity
        severity_levels = [result.severity for result in results]
        overall_severity = max(severity_levels, key=lambda x: self._severity_rank(x))
        
        # Create summary
        regression_count = sum(1 for result in results if result.is_regression)
        regression_detected = regression_count > 0
        
        if not regression_detected:
            summary = "✅ No significant performance regression detected"
        else:
            major_regressions = [r for r in results if r.is_regression and r.severity in [RegressionSeverity.MAJOR, RegressionSeverity.CRITICAL]]
            if major_regressions:
                summary = f"❌ CRITICAL: {len(major_regressions)} major regression(s) detected: {', '.join([r.metric_name for r in major_regressions])}"
            else:
                summary = f"⚠️  WARNING: {regression_count} minor/moderate regression(s) detected"
        
        analysis = RegressionAnalysis(
            baseline_timestamp=baseline["timestamp"],
            current_timestamp=current["timestamp"],
            overall_severity=overall_severity,
            regression_detected=regression_detected,
            results=results,
            summary=summary
        )
        
        return analysis
    
    def _calculate_percentage_change(self, baseline: float, current: float) -> float:
        """Calculate percentage change from baseline to current"""
        if baseline == 0:
            return 0.0 if current == 0 else float('inf')
        return ((current - baseline) / baseline) * 100
    
    def _evaluate_throughput_regression(self, decrease_percentage: float) -> RegressionSeverity:
        """Evaluate throughput regression severity (decrease_percentage should be positive for degradation)"""
        if decrease_percentage >= self.thresholds.throughput_degradation_critical:
            return RegressionSeverity.CRITICAL
        elif decrease_percentage >= self.thresholds.throughput_degradation_major:
            return RegressionSeverity.MAJOR
        elif decrease_percentage >= self.thresholds.throughput_degradation_moderate:
            return RegressionSeverity.MODERATE
        elif decrease_percentage >= self.thresholds.throughput_degradation_minor:
            return RegressionSeverity.MINOR
        else:
            return RegressionSeverity.NONE
    
    def _evaluate_latency_regression(self, increase_percentage: float) -> RegressionSeverity:
        """Evaluate latency regression severity (increase_percentage should be positive for degradation)"""
        if increase_percentage >= self.thresholds.latency_increase_critical:
            return RegressionSeverity.CRITICAL
        elif increase_percentage >= self.thresholds.latency_increase_major:
            return RegressionSeverity.MAJOR
        elif increase_percentage >= self.thresholds.latency_increase_moderate:
            return RegressionSeverity.MODERATE
        elif increase_percentage >= self.thresholds.latency_increase_minor:
            return RegressionSeverity.MINOR
        else:
            return RegressionSeverity.NONE
    
    def _evaluate_error_rate_regression(self, increase_percentage: float) -> RegressionSeverity:
        """Evaluate error rate regression severity"""
        if increase_percentage >= self.thresholds.error_rate_increase_critical:
            return RegressionSeverity.CRITICAL
        elif increase_percentage >= self.thresholds.error_rate_increase_major:
            return RegressionSeverity.MAJOR
        elif increase_percentage >= self.thresholds.error_rate_increase_moderate:
            return RegressionSeverity.MODERATE
        elif increase_percentage >= self.thresholds.error_rate_increase_minor:
            return RegressionSeverity.MINOR
        else:
            return RegressionSeverity.NONE
    
    def _severity_rank(self, severity: RegressionSeverity) -> int:
        """Get numeric rank for severity (higher = more severe)"""
        severity_ranks = {
            RegressionSeverity.NONE: 0,
            RegressionSeverity.MINOR: 1,
            RegressionSeverity.MODERATE: 2,
            RegressionSeverity.MAJOR: 3,
            RegressionSeverity.CRITICAL: 4
        }
        return severity_ranks.get(severity, 0)
    
    def print_regression_analysis(self, analysis: RegressionAnalysis):
        """Print detailed regression analysis"""
        print("\n" + "="*80)
        print("PERFORMANCE REGRESSION ANALYSIS")
        print("="*80)
        print(f"Baseline: {analysis.baseline_timestamp}")
        print(f"Current:  {analysis.current_timestamp}")
        print(f"Overall Severity: {analysis.overall_severity.value.upper()}")
        print(f"Regression Detected: {'YES' if analysis.regression_detected else 'NO'}")
        print("-"*80)
        
        print(analysis.summary)
        
        if analysis.results:
            print("\nDETAILED ANALYSIS:")
            print("-"*80)
            
            for result in analysis.results:
                status_icon = "❌" if result.is_regression else "✅"
                severity_str = f"[{result.severity.value.upper()}]" if result.is_regression else "[OK]"
                
                print(f"{status_icon} {result.metric_name:<20} {severity_str:<12} {result.description}")
        
        print("="*80)
    
    def generate_ci_report(self, analysis: RegressionAnalysis, output_file: Optional[str] = None) -> Dict:
        """Generate CI/CD friendly report"""
        report = {
            "regression_detected": analysis.regression_detected,
            "overall_severity": analysis.overall_severity.value,
            "exit_code": 1 if analysis.regression_detected and analysis.overall_severity in [RegressionSeverity.MAJOR, RegressionSeverity.CRITICAL] else 0,
            "summary": analysis.summary,
            "baseline_timestamp": analysis.baseline_timestamp,
            "current_timestamp": analysis.current_timestamp,
            "metrics": {},
            "regressions": []
        }
        
        for result in analysis.results:
            report["metrics"][result.metric_name] = {
                "baseline_value": result.baseline_value,
                "current_value": result.current_value,
                "change_percentage": result.change_percentage,
                "is_regression": result.is_regression,
                "severity": result.severity.value,
                "description": result.description
            }
            
            if result.is_regression:
                report["regressions"].append({
                    "metric": result.metric_name,
                    "severity": result.severity.value,
                    "change_percentage": result.change_percentage,
                    "description": result.description
                })
        
        if output_file:
            with open(output_file, 'w') as f:
                json.dump(report, f, indent=2)
            logger.info(f"CI report saved to: {output_file}")
        
        return report
    
    def list_baselines(self) -> List[Dict]:
        """List available baselines"""
        baselines = []
        
        for baseline_file in self.baseline_dir.glob("*.json"):
            try:
                with open(baseline_file, 'r') as f:
                    baseline = json.load(f)
                
                baselines.append({
                    "file": str(baseline_file),
                    "name": baseline.get("baseline_name", baseline_file.stem),
                    "timestamp": baseline.get("timestamp"),
                    "vector_size": baseline.get("environment", {}).get("vector_size"),
                    "test_type": baseline.get("environment", {}).get("test_type"),
                    "throughput": baseline.get("metrics", {}).get("throughput_ops_per_second"),
                    "p95_latency": baseline.get("metrics", {}).get("p95_latency_ms")
                })
                
            except Exception as e:
                logger.warning(f"Failed to load baseline {baseline_file}: {e}")
        
        return sorted(baselines, key=lambda x: x.get("timestamp", ""))
    
    def cleanup_old_results(self, days_to_keep: int = 30):
        """Cleanup old regression test results"""
        cutoff_date = datetime.now() - timedelta(days=days_to_keep)
        
        removed_count = 0
        for result_file in self.results_dir.glob("*.json"):
            try:
                file_time = datetime.fromtimestamp(result_file.stat().st_mtime)
                if file_time < cutoff_date:
                    result_file.unlink()
                    removed_count += 1
            except Exception as e:
                logger.warning(f"Failed to process {result_file}: {e}")
        
        logger.info(f"Cleaned up {removed_count} old result files")

def load_config_file(config_path: str) -> LoadTestConfig:
    """Load configuration from JSON file"""
    try:
        with open(config_path, 'r') as f:
            config_data = json.load(f)
        
        return LoadTestConfig(**config_data)
    except Exception as e:
        raise LoadTestError(f"Failed to load configuration file: {e}")

def main():
    parser = argparse.ArgumentParser(description="Automated Performance Regression Testing")
    parser.add_argument("--baseline", action="store_true", help="Create new baseline")
    parser.add_argument("--test", action="store_true", help="Run regression test")
    parser.add_argument("--compare", action="store_true", help="Compare two result files")
    parser.add_argument("--config", help="Path to load test configuration file")
    parser.add_argument("--baseline-file", help="Path to baseline file")
    parser.add_argument("--current-file", help="Path to current results file")
    parser.add_argument("--baseline-name", help="Name for the baseline")
    parser.add_argument("--output-report", help="Output file for CI report")
    parser.add_argument("--list-baselines", action="store_true", help="List available baselines")
    parser.add_argument("--cleanup-days", type=int, default=30, help="Days to keep regression results")
    parser.add_argument("--cleanup", action="store_true", help="Cleanup old results")
    parser.add_argument("--thresholds", help="Path to custom regression thresholds JSON file")
    
    args = parser.parse_args()
    
    try:
        # Load custom thresholds if provided
        thresholds = None
        if args.thresholds:
            try:
                with open(args.thresholds, 'r') as f:
                    threshold_data = json.load(f)
                    thresholds = RegressionThresholds(**threshold_data)
            except Exception as e:
                logger.error(f"Failed to load thresholds: {e}")
                sys.exit(1)
        
        # Initialize regression tester
        tester = PerformanceRegressionTester(thresholds)
        
        if args.list_baselines:
            baselines = tester.list_baselines()
            print("\nAVAILABLE BASELINES:")
            print("="*80)
            for baseline in baselines:
                print(f"Name: {baseline['name']}")
                print(f"  File: {baseline['file']}")
                print(f"  Timestamp: {baseline['timestamp']}")
                print(f"  Vector Size: {baseline['vector_size']}d")
                print(f"  Test Type: {baseline['test_type']}")
                print(f"  Throughput: {baseline['throughput']:.2f} ops/sec")
                print(f"  P95 Latency: {baseline['p95_latency']:.2f} ms")
                print()
            return
        
        if args.cleanup:
            tester.cleanup_old_results(args.cleanup_days)
            return
        
        if args.baseline:
            if not args.config:
                logger.error("--config is required for baseline creation")
                sys.exit(1)
            
            config = load_config_file(args.config)
            baseline = tester.create_baseline(config, args.baseline_name)
            print(f"✅ Baseline created: {baseline['baseline_name']}")
            
        elif args.test:
            if not args.config or not args.baseline_file:
                logger.error("--config and --baseline-file are required for regression testing")
                sys.exit(1)
            
            config = load_config_file(args.config)
            analysis = tester.run_regression_test(config, args.baseline_file)
            
            # Print analysis
            tester.print_regression_analysis(analysis)
            
            # Generate CI report
            ci_report = tester.generate_ci_report(analysis, args.output_report)
            
            # Exit with appropriate code for CI/CD
            sys.exit(ci_report["exit_code"])
            
        elif args.compare:
            if not args.baseline_file or not args.current_file:
                logger.error("--baseline-file and --current-file are required for comparison")
                sys.exit(1)
            
            # Load files and compare
            with open(args.baseline_file, 'r') as f:
                baseline = json.load(f)
            with open(args.current_file, 'r') as f:
                current = json.load(f)
            
            analysis = tester.analyze_regression(baseline, current)
            tester.print_regression_analysis(analysis)
            
            # Generate CI report
            ci_report = tester.generate_ci_report(analysis, args.output_report)
            sys.exit(ci_report["exit_code"])
            
        else:
            logger.error("One of --baseline, --test, --compare, --list-baselines, or --cleanup must be specified")
            sys.exit(1)
        
    except KeyboardInterrupt:
        logger.info("Regression test interrupted by user")
        sys.exit(1)
    except LoadTestError as e:
        logger.error(f"Regression test error: {e}")
        sys.exit(1)
    except Exception as e:
        logger.error(f"Unexpected error: {e}")
        sys.exit(1)

if __name__ == "__main__":
    main()
