# Survives the loss of a zone, and cannot be deleted by accident.
environment         = "prod"
vpc_cidr            = "10.30.0.0/16"
zone_count          = 3
single_nat_gateway  = false
deletion_protection = true

node_instance_types = ["t3.large"]
node_min_size       = 3
node_desired_size   = 3
node_max_size       = 6
