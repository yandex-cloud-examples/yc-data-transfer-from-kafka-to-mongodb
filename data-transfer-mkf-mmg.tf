# Infrastructure for the Yandex Cloud Managed Service for Apache Kafka®, Yandex StoreDoc, and Data Transfer
#
# RU: https://yandex.cloud/ru/docs/data-transfer/tutorials/mkf-to-mmg
# EN: https://yandex.cloud/en/docs/data-transfer/tutorials/mkf-to-mmg

#
# Specify the following settings:
locals {
  # Source Managed Service for Apache Kafka® cluster settings:
  source_kf_version    = "" # Desired version of Apache Kafka®. For available versions, see the documentation main page: https://yandex.cloud/en/docs/managed-kafka/.
  source_user_password = "" # Apache Kafka® user's password

  # Target Yandex StoreDoc cluster settings:
  target_mg_version    = "" # Desired version of Yandex StoreDoc. For available versions, see the documentation main page: https://yandex.cloud/en/docs/storedoc/.
  target_user_password = "" # Yandex StoreDoc user's password

  # Specify this setting ONLY AFTER the clusters are created. Then run "terraform apply" command again.
  transfer_enabled   = 0  # Set to 1 to enable Transfer

  # The following settings are predefined. Change them only if necessary.
  network_name         = "network"               # Name of the network
  subnet_name          = "subnet-a"              # Name of the subnet
  kf_cluster_name      = "kafka-cluster"         # Name of the Apache Kafka® cluster
  kf_username          = "mkf-user"              # Username of the Apache Kafka® cluster
  kf_topic             = "sensors"               # Name of the Apache Kafka® topic
  mg_cluster_name      = "storedoc-cluster"      # Name of the Yandex StoreDoc cluster
  mg_db_name           = "db1"                   # Name of the Yandex StoreDoc cluster database
  mg_username          = "mmg-user"              # Username of the Yandex StoreDoc cluster
  source_endpoint_name = "mkf-source"            # Name of the source endpoint for the Managed Service for Apache Kafka® cluster
  target_endpoint_name = "storedoc-target"       # Name of the target endpoint for the Yandex StoreDoc cluster
  transfer_name        = "mkf-storedoc-transfer" # Name of the transfer from the Managed Service for Apache Kafka® to the Yandex StoreDoc
}

# Network infrastructure

resource "yandex_vpc_network" "network" {
  description = "Network for the Managed Service for Apache Kafka® and Yandex StoreDoc clusters"
  name        = local.network_name
}

resource "yandex_vpc_subnet" "subnet-a" {
  description    = "Subnet in the ru-central1-a availability zone"
  name           = local.subnet_name
  zone           = "ru-central1-a"
  network_id     = yandex_vpc_network.network.id
  v4_cidr_blocks = ["10.1.0.0/16"]
}

resource "yandex_vpc_security_group" "clusters-security-group" {
  description = "Security group for the Managed Service for Apache Kafka and Yandex StoreDoc clusters"
  network_id  = yandex_vpc_network.network.id

  ingress {
    description    = "Allow connections to the Managed Service for Apache Kafka® cluster from the Internet"
    protocol       = "TCP"
    port           = 9091
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description    = "Allow connections to the Yandex StoreDoc cluster from the Internet"
    protocol       = "TCP"
    port           = 27018
    v4_cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description    = "The rule allows all outgoing traffic"
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
    from_port      = 0
    to_port        = 65535
  }
}

# Infrastructure for the Managed Service for Apache Kafka® cluster

resource "yandex_mdb_kafka_cluster" "kafka-cluster" {
  description        = "Managed Service for Apache Kafka® cluster"
  name               = local.kf_cluster_name
  environment        = "PRODUCTION"
  network_id         = yandex_vpc_network.network.id
  security_group_ids = [yandex_vpc_security_group.clusters-security-group.id]

  config {
    brokers_count    = 1
    version          = local.source_kf_version
    zones            = ["ru-central1-a"]
    assign_public_ip = true # Required for connection from the Internet
    kafka {
      resources {
        resource_preset_id = "s2.micro" # 2 vCPU, 8 GB RAM
        disk_type_id       = "network-hdd"
        disk_size          = 10 # GB
      }

      kafka_config {}
    }
  }
}

# Topic of the Managed Service for Apache Kafka® cluster
resource "yandex_mdb_kafka_topic" "sensors" {
  cluster_id         = yandex_mdb_kafka_cluster.kafka-cluster.id
  name               = local.kf_topic
  partitions         = 2
  replication_factor = 1
}

# User of the Managed Service for Apache Kafka® cluster
resource "yandex_mdb_kafka_user" "mkf-user" {
  cluster_id = yandex_mdb_kafka_cluster.kafka-cluster.id
  name       = local.kf_username
  password   = local.source_user_password
  permission {
    topic_name = yandex_mdb_kafka_topic.sensors.name
    role       = "ACCESS_ROLE_CONSUMER"
  }
  permission {
    topic_name = yandex_mdb_kafka_topic.sensors.name
    role       = "ACCESS_ROLE_PRODUCER"
  }
}

# Infrastructure for the Yandex StoreDoc cluster

resource "yandex_mdb_mongodb_cluster" "mongodb-cluster" {
  description        = "Yandex StoreDoc cluster"
  name               = local.mg_cluster_name
  environment        = "PRODUCTION"
  network_id         = yandex_vpc_network.network.id
  security_group_ids = [yandex_vpc_security_group.clusters-security-group.id]

  cluster_config {
    version = local.target_mg_version
  }

  resources_mongod {
    resource_preset_id = "s2.micro" # 2 vCPU, 8 GB RAM
    disk_type_id       = "network-hdd"
    disk_size          = 10 # GB
  }

  host {
    zone_id          = "ru-central1-a"
    subnet_id        = yandex_vpc_subnet.subnet-a.id
    assign_public_ip = true # Required for connection from the Internet
  }
}

# Database of the Yandex StoreDoc cluster
resource "yandex_mdb_mongodb_database" "db1" {
  cluster_id = yandex_mdb_mongodb_cluster.mongodb-cluster.id
  name       = local.mg_db_name
}

# User of the Yandex StoreDoc cluster
resource "yandex_mdb_mongodb_user" "mmg-user" {
  cluster_id = yandex_mdb_mongodb_cluster.mongodb-cluster.id
  name       = local.mg_username
  password   = local.target_user_password
  permission {
    database_name = yandex_mdb_mongodb_database.db1.name
    roles         = ["readWrite"]
  }
}

# Data Transfer infrastructure

resource "yandex_datatransfer_endpoint" "mkf-source" {
  description = "Source endpoint for the Managed Service for Apache Kafka® cluster"
  count       = local.transfer_enabled
  name        = local.source_endpoint_name

  settings {
    kafka_source {
      connection {
        cluster_id = yandex_mdb_kafka_cluster.kafka-cluster.id
      }

      auth {
        sasl {
          user = local.kf_username

          password {
            raw = local.source_user_password
          }
        }
      }

      topic_names = [local.kf_topic]

      parser {
        json_parser {
          data_schema {
            fields {
              fields {
                name = "device_id"
                type = "UTF8"
                key  = true
              }

              fields {
                name = "datetime"
                type = "UTF8"
              }

              fields {
                name = "latitude"
                type = "DOUBLE"
              }

              fields {
                name = "longitude"
                type = "DOUBLE"
              }

              fields {
                name = "altitude"
                type = "DOUBLE"
              }

              fields {
                name = "speed"
                type = "DOUBLE"
              }

              fields {
                name = "battery_voltage"
                type = "DOUBLE"
              }

              fields {
                name = "cabin_temperature"
                type = "UINT16"
              }

              fields {
                name = "fuel_level"
                type = "UINT16"
              }
            }
          }
        }
      }
    }
  }
}

resource "yandex_datatransfer_endpoint" "storedoc-target" {
  description = "Target endpoint for the Yandex StoreDoc cluster"
  count       = local.transfer_enabled
  name        = local.target_endpoint_name
  
  settings {
    mongo_target {
      database       = local.mg_db_name
      cleanup_policy = "DISABLED"

      connection {
        connection_options {
          mdb_cluster_id = yandex_mdb_mongodb_cluster.mongodb-cluster.id
          auth_source    = local.mg_db_name
          user           = local.mg_username
        
          password {
            raw = local.target_user_password
          }
        }
      }
    }
  }
}

resource "yandex_datatransfer_transfer" "mkf-storedoc-transfer" {
  count       = local.transfer_enabled
  description = "Transfer from the Managed Service for Apache Kafka® to the Yandex StoreDoc"
  name        = local.transfer_name
  source_id   = yandex_datatransfer_endpoint.mkf-source[0].id
  target_id   = yandex_datatransfer_endpoint.storedoc-target[0].id
  type        = "INCREMENT_ONLY" # Replication data
}
