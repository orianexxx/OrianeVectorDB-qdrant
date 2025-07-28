#!/usr/bin/env python3
"""
Migration script to migrate Qdrant data from Docker Compose to Kubernetes deployment.

This script:
1. Exports data from existing Docker-based Qdrant instance
2. Imports collections to the new Kubernetes Qdrant deployment
3. Maintains vector IDs and all metadata during migration
4. Verifies data integrity after migration

Usage:
    python3 migrate-from-docker.py --source-url http://localhost:6333 --target-url http://localhost:6333
    python3 migrate-from-docker.py --config migration-config.json
"""

import argparse
import json
import logging
import os
import sys
import time
from datetime import datetime
from pathlib import Path
from typing import Dict, List, Optional, Tuple, Any

import requests
from qdrant_client import QdrantClient, models
from qdrant_client.http.exceptions import ResponseHandlingException
from dotenv import load_dotenv

# Load environment variables
load_dotenv(".env.k8s")

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s',
    handlers=[
        logging.StreamHandler(sys.stdout),
        logging.FileHandler(f'migration-{datetime.now().strftime("%Y%m%d-%H%M%S")}.log')
    ]
)
logger = logging.getLogger(__name__)

class QdrantMigrationError(Exception):
    """Custom exception for migration errors"""
    pass

class QdrantMigrator:
    """Handles migration of Qdrant data from Docker to Kubernetes deployment"""
    
    def __init__(self, source_url: str, target_url: str, source_api_key: Optional[str] = None, 
                 target_api_key: Optional[str] = None, batch_size: int = 100):
        self.source_url = source_url
        self.target_url = target_url
        self.batch_size = batch_size
        
        # Initialize clients
        try:
            self.source_client = QdrantClient(url=source_url, api_key=source_api_key)
            self.target_client = QdrantClient(url=target_url, api_key=target_api_key)
            logger.info(f"Initialized clients for source: {source_url}, target: {target_url}")
        except Exception as e:
            raise QdrantMigrationError(f"Failed to initialize Qdrant clients: {e}")
        
        self.migration_stats = {
            'collections_migrated': 0,
            'total_points_migrated': 0,
            'start_time': datetime.now(),
            'errors': []
        }
    
    def verify_connections(self) -> Tuple[bool, bool]:
        """Verify connectivity to both source and target instances"""
        logger.info("Verifying connections to source and target instances...")
        
        source_healthy = False
        target_healthy = False
        
        try:
            self.source_client.get_collections()
            source_healthy = True
            logger.info("✅ Source connection verified")
        except Exception as e:
            logger.error(f"❌ Source connection failed: {e}")
        
        try:
            self.target_client.get_collections()
            target_healthy = True
            logger.info("✅ Target connection verified")
        except Exception as e:
            logger.error(f"❌ Target connection failed: {e}")
        
        return source_healthy, target_healthy
    
    def get_collection_info(self, client: QdrantClient, collection_name: str) -> Dict:
        """Get detailed information about a collection"""
        try:
            info = client.get_collection(collection_name)
            return {
                'name': collection_name,
                'vectors_count': info.points_count,
                'config': {
                    'vector_size': info.config.params.vectors.size,
                    'distance': info.config.params.vectors.distance.name,
                },
                'payload_schema': dict(info.payload_schema) if info.payload_schema else {}
            }
        except Exception as e:
            logger.error(f"Failed to get collection info for {collection_name}: {e}")
            return {}
    
    def list_collections(self, client: QdrantClient) -> List[str]:
        """List all collections in a Qdrant instance"""
        try:
            collections = client.get_collections()
            return [c.name for c in collections.collections]
        except Exception as e:
            logger.error(f"Failed to list collections: {e}")
            return []
    
    def create_collection_if_not_exists(self, collection_name: str, source_config: Dict) -> bool:
        """Create collection in target if it doesn't exist"""
        try:
            target_collections = self.list_collections(self.target_client)
            
            if collection_name in target_collections:
                logger.info(f"Collection '{collection_name}' already exists in target")
                return True
            
            logger.info(f"Creating collection '{collection_name}' in target...")
            
            # Map distance string to enum
            distance_map = {
                'COSINE': models.Distance.COSINE,
                'EUCLID': models.Distance.EUCLID,
                'DOT': models.Distance.DOT
            }
            
            distance = distance_map.get(source_config['config']['distance'], models.Distance.COSINE)
            
            self.target_client.create_collection(
                collection_name=collection_name,
                vectors_config=models.VectorParams(
                    size=source_config['config']['vector_size'],
                    distance=distance
                )
            )
            
            logger.info(f"✅ Collection '{collection_name}' created successfully")
            return True
            
        except Exception as e:
            logger.error(f"❌ Failed to create collection '{collection_name}': {e}")
            return False
    
    def export_collection_data(self, collection_name: str) -> List[Dict]:
        """Export all data from a collection"""
        logger.info(f"Exporting data from collection '{collection_name}'...")
        
        all_points = []
        offset = None
        
        try:
            while True:
                # Scroll through all points in the collection
                result, next_offset = self.source_client.scroll(
                    collection_name=collection_name,
                    limit=self.batch_size,
                    offset=offset,
                    with_payload=True,
                    with_vectors=True
                )
                
                if not result:
                    break
                
                all_points.extend(result)
                
                if next_offset is None:
                    break
                    
                offset = next_offset
                
                if len(all_points) % (self.batch_size * 10) == 0:
                    logger.info(f"Exported {len(all_points)} points so far...")
            
            logger.info(f"✅ Exported {len(all_points)} points from '{collection_name}'")
            return all_points
            
        except Exception as e:
            logger.error(f"❌ Failed to export data from '{collection_name}': {e}")
            return []
    
    def import_collection_data(self, collection_name: str, points_data: List[Dict]) -> bool:
        """Import data into target collection"""
        if not points_data:
            logger.warning(f"No data to import for collection '{collection_name}'")
            return True
        
        logger.info(f"Importing {len(points_data)} points to collection '{collection_name}'...")
        
        try:
            # Convert points to the format expected by Qdrant
            points_to_upsert = []
            
            for point in points_data:
                points_to_upsert.append(
                    models.PointStruct(
                        id=point.id,
                        vector=point.vector,
                        payload=point.payload or {}
                    )
                )
            
            # Import in batches
            for i in range(0, len(points_to_upsert), self.batch_size):
                batch = points_to_upsert[i:i + self.batch_size]
                
                self.target_client.upsert(
                    collection_name=collection_name,
                    points=batch,
                    wait=True
                )
                
                if (i + len(batch)) % (self.batch_size * 10) == 0:
                    logger.info(f"Imported {i + len(batch)} points so far...")
            
            logger.info(f"✅ Successfully imported {len(points_to_upsert)} points to '{collection_name}'")
            return True
            
        except Exception as e:
            logger.error(f"❌ Failed to import data to '{collection_name}': {e}")
            return False
    
    def verify_migration(self, collection_name: str, source_info: Dict, imported_points: int) -> bool:
        """Verify that migration was successful"""
        logger.info(f"Verifying migration for collection '{collection_name}'...")
        
        try:
            # Get target collection info
            target_info = self.get_collection_info(self.target_client, collection_name)
            
            # Check point count
            if target_info['vectors_count'] != imported_points:
                logger.error(f"❌ Point count mismatch: expected {imported_points}, got {target_info['vectors_count']}")
                return False
            
            # Check configuration
            if target_info['config']['vector_size'] != source_info['config']['vector_size']:
                logger.error(f"❌ Vector size mismatch: expected {source_info['config']['vector_size']}, got {target_info['config']['vector_size']}")
                return False
            
            if target_info['config']['distance'] != source_info['config']['distance']:
                logger.error(f"❌ Distance metric mismatch: expected {source_info['config']['distance']}, got {target_info['config']['distance']}")
                return False
            
            # Sample a few points for data integrity check
            if imported_points > 0:
                sample_size = min(10, imported_points)
                source_sample, _ = self.source_client.scroll(
                    collection_name=collection_name,
                    limit=sample_size,
                    with_payload=True,
                    with_vectors=True
                )
                
                for source_point in source_sample:
                    target_point = self.target_client.retrieve(
                        collection_name=collection_name,
                        ids=[source_point.id],
                        with_payload=True,
                        with_vectors=True
                    )
                    
                    if not target_point or len(target_point) == 0:
                        logger.error(f"❌ Point {source_point.id} not found in target")
                        return False
                    
                    target_point = target_point[0]
                    
                    # Check vector equality (with small tolerance for floating point)
                    if not all(abs(a - b) < 1e-6 for a, b in zip(source_point.vector, target_point.vector)):
                        logger.error(f"❌ Vector mismatch for point {source_point.id}")
                        return False
                    
                    # Check payload equality
                    if source_point.payload != target_point.payload:
                        logger.error(f"❌ Payload mismatch for point {source_point.id}")
                        return False
            
            logger.info(f"✅ Migration verification successful for '{collection_name}'")
            return True
            
        except Exception as e:
            logger.error(f"❌ Migration verification failed for '{collection_name}': {e}")
            return False
    
    def migrate_collection(self, collection_name: str) -> bool:
        """Migrate a single collection"""
        logger.info(f"Starting migration for collection '{collection_name}'...")
        
        try:
            # Get source collection info
            source_info = self.get_collection_info(self.source_client, collection_name)
            if not source_info:
                logger.error(f"❌ Could not get source collection info for '{collection_name}'")
                return False
            
            logger.info(f"Source collection info: {json.dumps(source_info, indent=2)}")
            
            # Create collection in target
            if not self.create_collection_if_not_exists(collection_name, source_info):
                return False
            
            # Export data from source
            points_data = self.export_collection_data(collection_name)
            
            # Import data to target
            if not self.import_collection_data(collection_name, points_data):
                return False
            
            # Verify migration
            if not self.verify_migration(collection_name, source_info, len(points_data)):
                return False
            
            # Update stats
            self.migration_stats['collections_migrated'] += 1
            self.migration_stats['total_points_migrated'] += len(points_data)
            
            logger.info(f"✅ Successfully migrated collection '{collection_name}' with {len(points_data)} points")
            return True
            
        except Exception as e:
            error_msg = f"❌ Failed to migrate collection '{collection_name}': {e}"
            logger.error(error_msg)
            self.migration_stats['errors'].append(error_msg)
            return False
    
    def migrate_all_collections(self, specific_collections: Optional[List[str]] = None) -> bool:
        """Migrate all collections or specific ones"""
        logger.info("Starting full migration process...")
        
        # Verify connections
        source_healthy, target_healthy = self.verify_connections()
        if not source_healthy or not target_healthy:
            raise QdrantMigrationError("Cannot proceed with unhealthy connections")
        
        # Get collections to migrate
        source_collections = self.list_collections(self.source_client)
        
        if specific_collections:
            collections_to_migrate = [c for c in specific_collections if c in source_collections]
            missing_collections = [c for c in specific_collections if c not in source_collections]
            if missing_collections:
                logger.warning(f"Collections not found in source: {missing_collections}")
        else:
            collections_to_migrate = source_collections
        
        if not collections_to_migrate:
            logger.warning("No collections to migrate")
            return True
        
        logger.info(f"Collections to migrate: {collections_to_migrate}")
        
        # Migrate each collection
        successful_migrations = 0
        for collection_name in collections_to_migrate:
            if self.migrate_collection(collection_name):
                successful_migrations += 1
            else:
                logger.error(f"Failed to migrate collection: {collection_name}")
        
        # Print final stats
        self.print_migration_summary()
        
        return successful_migrations == len(collections_to_migrate)
    
    def print_migration_summary(self):
        """Print migration summary"""
        end_time = datetime.now()
        duration = end_time - self.migration_stats['start_time']
        
        logger.info("\n" + "="*60)
        logger.info("MIGRATION SUMMARY")
        logger.info("="*60)
        logger.info(f"Start time: {self.migration_stats['start_time']}")
        logger.info(f"End time: {end_time}")
        logger.info(f"Duration: {duration}")
        logger.info(f"Collections migrated: {self.migration_stats['collections_migrated']}")
        logger.info(f"Total points migrated: {self.migration_stats['total_points_migrated']}")
        
        if self.migration_stats['errors']:
            logger.info(f"Errors encountered: {len(self.migration_stats['errors'])}")
            for error in self.migration_stats['errors']:
                logger.error(f"  - {error}")
        else:
            logger.info("✅ No errors encountered")
        
        logger.info("="*60)

def load_migration_config(config_path: str) -> Dict:
    """Load migration configuration from JSON file"""
    try:
        with open(config_path, 'r') as f:
            return json.load(f)
    except Exception as e:
        raise QdrantMigrationError(f"Failed to load configuration file: {e}")

def main():
    parser = argparse.ArgumentParser(description="Migrate Qdrant data from Docker to Kubernetes")
    parser.add_argument("--source-url", help="Source Qdrant URL (e.g., http://localhost:6333)")
    parser.add_argument("--target-url", help="Target Qdrant URL (e.g., http://localhost:6333)")
    parser.add_argument("--source-api-key", help="Source Qdrant API key")
    parser.add_argument("--target-api-key", help="Target Qdrant API key")
    parser.add_argument("--config", help="Path to migration configuration JSON file")
    parser.add_argument("--collections", nargs="+", help="Specific collections to migrate")
    parser.add_argument("--batch-size", type=int, default=100, help="Batch size for data transfer")
    parser.add_argument("--dry-run", action="store_true", help="Perform a dry run without actual migration")
    
    args = parser.parse_args()
    
    try:
        # Load configuration from file or command line arguments
        if args.config:
            config = load_migration_config(args.config)
            source_url = config.get("source_url")
            target_url = config.get("target_url")
            source_api_key = config.get("source_api_key")
            target_api_key = config.get("target_api_key")
            collections = config.get("collections")
            batch_size = config.get("batch_size", 100)
        else:
            source_url = args.source_url
            target_url = args.target_url
            source_api_key = args.source_api_key
            target_api_key = args.target_api_key
            collections = args.collections
            batch_size = args.batch_size
        
        # Use environment variables as fallback
        source_url = source_url or os.getenv("SOURCE_QDRANT_URL", "http://localhost:6333")
        target_url = target_url or os.getenv("TARGET_QDRANT_URL", "http://localhost:6333") 
        source_api_key = source_api_key or os.getenv("SOURCE_QDRANT_API_KEY")
        target_api_key = target_api_key or os.getenv("TARGET_QDRANT_API_KEY")
        
        if not source_url or not target_url:
            logger.error("Source and target URLs must be provided")
            sys.exit(1)
        
        if args.dry_run:
            logger.info("🔍 DRY RUN MODE - No actual migration will be performed")
            # TODO: Implement dry run logic
            return
        
        logger.info(f"Starting migration from {source_url} to {target_url}")
        
        # Initialize migrator
        migrator = QdrantMigrator(
            source_url=source_url,
            target_url=target_url,
            source_api_key=source_api_key,
            target_api_key=target_api_key,
            batch_size=batch_size
        )
        
        # Perform migration
        success = migrator.migrate_all_collections(specific_collections=collections)
        
        if success:
            logger.info("🎉 Migration completed successfully!")
            sys.exit(0)
        else:
            logger.error("❌ Migration completed with errors")
            sys.exit(1)
            
    except KeyboardInterrupt:
        logger.info("Migration interrupted by user")
        sys.exit(1)
    except QdrantMigrationError as e:
        logger.error(f"Migration error: {e}")
        sys.exit(1)
    except Exception as e:
        logger.error(f"Unexpected error: {e}")
        sys.exit(1)

if __name__ == "__main__":
    main()
